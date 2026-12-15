package com.planblindbox.mod.auth;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.planblindbox.mod.domain.BadRequest;
import java.time.Instant;
import java.sql.Timestamp;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.HexFormat;
import java.util.Map;
import java.util.UUID;
import java.util.function.Supplier;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

/** OPAQUE-only account registration and login endpoints for protocol V2. */
@RestController
@RequestMapping("/api/v2/auth")
public class OpaqueAuthController {
    public record RegistrationStart(String username, String email, String gender,
                                    String registrationRequest) {}
    public record RegistrationFinish(String challengeId, String username, String email, String gender,
            String registrationRecord, String serverStaticPublicKey, JsonNode wrappedAmk) {}
    public record LoginStart(String email, String startLoginRequest) {}
    public record LoginFinish(String challengeId, String finishLoginRequest) {}
    public record LoginResponse(String accessToken, long expiresIn,
            AuthService.Profile user, JsonNode wrappedAmk, String serverStaticPublicKey,
            String credentialChangeTicket) {}
    public record CredentialChangeStart(String registrationRequest,
            String credentialChangeTicket) {}
    public record CredentialChangeFinish(String challengeId, String registrationRecord,
            String serverStaticPublicKey, JsonNode wrappedAmk) {}
    public record CredentialChangeResponse(String accessToken, long expiresIn) {}
    private record CredentialChangeChallenge(long userId, String opaqueUserIdentifier,
            long credentialVersion, String serverStaticPublicKey,
            Timestamp expiresAt, Timestamp consumedAt) {}
    private record LoginChallenge(Long userId, Long credentialVersion) {}
    private record CredentialChangeStartContext(String opaqueUserIdentifier,
            long credentialVersion, String serverStaticPublicKey, String ticketHash) {}

    private static final int MAX_OPAQUE_PROTOCOL_MESSAGE_CHARS = 100_000;

    private final UserRepository users;
    private final TokenService tokens;
    private final OpaqueProtocolClient opaque;
    private final JdbcTemplate jdbc;
    private final ObjectMapper mapper;
    private final OpaqueAuthRateLimiter rateLimiter;
    private final TransactionTemplate transaction;
    private final TransactionTemplate nonTransactional;
    private final SecureRandom random = new SecureRandom();

    public OpaqueAuthController(UserRepository users, TokenService tokens,
            OpaqueProtocolClient opaque, JdbcTemplate jdbc, ObjectMapper mapper,
            OpaqueAuthRateLimiter rateLimiter, PlatformTransactionManager transactionManager) {
        this.users = users;
        this.tokens = tokens;
        this.opaque = opaque;
        this.jdbc = jdbc;
        this.mapper = mapper;
        this.rateLimiter = rateLimiter;
        this.transaction = new TransactionTemplate(transactionManager);
        // These explicit phases must commit independently even if a future caller
        // happens to invoke this workflow from an existing transaction.
        this.transaction.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
        this.nonTransactional = new TransactionTemplate(transactionManager);
        this.nonTransactional.setPropagationBehavior(TransactionDefinition.PROPAGATION_NOT_SUPPORTED);
    }

    @PostMapping("/register/start")
    public Map<String, Object> registrationStart(@RequestBody RegistrationStart request,
            HttpServletRequest httpRequest) {
        if (request == null) throw new BadRequest("注册信息无效");
        String email = PasswordRules.email(request.email());
        PasswordRules.username(request.username());
        PasswordRules.gender(request.gender());
        requireProtocolMessage(request.registrationRequest(), MAX_OPAQUE_PROTOCOL_MESSAGE_CHARS, "OPAQUE 注册请求");
        rateLimiter.checkRegistrationStart(email, httpRequest.getRemoteAddr());
        if (users.byEmail(email) != null) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "该邮箱已经注册");
        }
        jdbc.update("DELETE FROM opaque_registration_challenge WHERE expires_at<NOW() OR " +
            "(consumed_at IS NOT NULL AND created_at<DATE_SUB(NOW(),INTERVAL 1 DAY))");
        Integer pending = jdbc.queryForObject("SELECT COUNT(*) FROM opaque_registration_challenge " +
            "WHERE email=? AND consumed_at IS NULL AND expires_at>NOW()", Integer.class, email);
        if (pending != null && pending >= 5) {
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS, "注册请求过于频繁，请稍后再试");
        }
        String opaqueIdentifier = java.util.UUID.randomUUID().toString().replace("-", "");
        Map<String, Object> response = callWithoutTransaction(() -> opaque.registrationStart(opaqueIdentifier, request.registrationRequest()));
        String publicKey = String.valueOf(response.get("serverStaticPublicKey"));
        String challengeId = java.util.UUID.randomUUID().toString();
        jdbc.update("INSERT INTO opaque_registration_challenge " +
            "(challenge_id,email,opaque_user_identifier,username,gender,server_static_public_key,expires_at) " +
            "VALUES(?,?,?,?,?,?,DATE_ADD(NOW(),INTERVAL 5 MINUTE))",
            challengeId, email, opaqueIdentifier, PasswordRules.username(request.username()),
            PasswordRules.gender(request.gender()), publicKey);
        return Map.of(
            "challengeId", challengeId,
            "clientIdentifier", opaqueIdentifier,
            "registrationResponse", response.get("registrationResponse"),
            "serverStaticPublicKey", publicKey);
    }

    @PostMapping("/register/finish")
    public AuthService.Profile registrationFinish(@RequestBody RegistrationFinish request) {
        if (request == null) throw new BadRequest("注册信息无效");
        String email = PasswordRules.email(request.email());
        String username = PasswordRules.username(request.username());
        String gender = PasswordRules.gender(request.gender());
        requireProtocolMessage(request.registrationRecord(), MAX_OPAQUE_PROTOCOL_MESSAGE_CHARS, "OPAQUE 注册凭据");
        validateWrappedAmk(request.wrappedAmk());
        if (request.challengeId() == null ||
            !request.challengeId().matches("[0-9a-fA-F-]{36}")) {
            throw new BadRequest("注册挑战无效或已过期");
        }

        // Read and validate the challenge before calling the internal OPAQUE service.
        String challengePublicKey = transaction.execute(status -> {
            var rows = jdbc.query("SELECT email,username,gender,server_static_public_key " +
                "FROM opaque_registration_challenge WHERE challenge_id=? AND consumed_at IS NULL " +
                "AND expires_at>NOW()", (rs, i) -> new String[]{
                    rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4)}, request.challengeId());
            if (rows.isEmpty()) throw new BadRequest("注册挑战无效或已过期");
            String[] row = rows.get(0);
            if (!row[0].equals(email) || !row[1].equals(username) || !row[2].equals(gender) ||
                !row[3].equals(request.serverStaticPublicKey())) {
                throw new BadRequest("注册信息与 OPAQUE 挑战不匹配");
            }
            return row[3];
        });

        // Network I/O is deliberately outside the database transaction.
        String expectedPublicKey = callWithoutTransaction(opaque::serverPublicKey);
        if (!expectedPublicKey.equals(challengePublicKey) ||
            !expectedPublicKey.equals(request.serverStaticPublicKey())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                "OPAQUE 服务端公钥不匹配，已拒绝注册");
        }

        return transaction.execute(status -> {
            var challengeRows = jdbc.query("SELECT email,opaque_user_identifier,username,gender,server_static_public_key " +
                "FROM opaque_registration_challenge WHERE challenge_id=? AND consumed_at IS NULL " +
                "AND expires_at>NOW() FOR UPDATE", (rs, i) -> new String[]{
                    rs.getString(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5)}, request.challengeId());
            if (challengeRows.isEmpty()) throw new BadRequest("注册挑战无效或已过期");
            String[] challenge = challengeRows.get(0);
            if (!challenge[0].equals(email) || !challenge[2].equals(username) ||
                !challenge[3].equals(gender) || !challenge[4].equals(expectedPublicKey)) {
                throw new BadRequest("注册信息与 OPAQUE 挑战不匹配");
            }
            if (users.lockEmail(email) != null) {
                throw new ResponseStatusException(HttpStatus.CONFLICT, "该邮箱已经注册");
            }
            long id = users.insertOpaque(username, email, gender);
            users.insertOpaqueCredential(id, challenge[1], request.registrationRecord(),
                request.wrappedAmk().toString(), expectedPublicKey);
            int consumed = jdbc.update("UPDATE opaque_registration_challenge SET consumed_at=NOW() " +
                "WHERE challenge_id=? AND consumed_at IS NULL", request.challengeId());
            if (consumed != 1) throw new BadRequest("注册挑战无效或已过期");
            return AuthService.profile(users.byId(id));
        });
    }

    @PostMapping("/login/start")
    public Map<String, Object> loginStart(@RequestBody LoginStart request,
            HttpServletRequest httpRequest) {
        if (request == null) throw new BadRequest("登录信息无效");
        String email = PasswordRules.email(request.email());
        requireProtocolMessage(request.startLoginRequest(), MAX_OPAQUE_PROTOCOL_MESSAGE_CHARS, "OPAQUE 登录请求");
        rateLimiter.checkLoginStart(email, httpRequest.getRemoteAddr());
        jdbc.update("DELETE FROM opaque_login_challenge WHERE expires_at<NOW() OR " +
            "(consumed_at IS NOT NULL AND created_at<DATE_SUB(NOW(),INTERVAL 1 DAY))");
        Integer pending = jdbc.queryForObject("SELECT COUNT(*) FROM opaque_login_challenge " +
            "WHERE user_id IS NOT NULL AND user_id=(SELECT user_id FROM community_user WHERE email=?) " +
            "AND consumed_at IS NULL AND expires_at>NOW()", Integer.class, email);
        if (pending != null && pending >= 5) {
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS, "登录请求过于频繁，请稍后再试");
        }
        UserRepository.User user = users.byEmail(email);
        UserRepository.OpaqueCredential credential = user == null || !"ACTIVE".equals(user.status())
            ? null : users.opaqueCredential(user.id());
        // Unknown/legacy accounts receive a decoy OPAQUE response so the
        // first round-trip does not reveal whether an email exists.
        String clientIdentifier = credential == null ? "00000000000000000000000000000000"
            : credential.opaqueUserIdentifier();
        String record = credential == null ? callWithoutTransaction(opaque::decoyRegistrationRecord)
            : credential.registrationRecord();
        Map<String, Object> response = callWithoutTransaction(() -> opaque.loginStart(clientIdentifier, record,
            request.startLoginRequest()));
        String challengeId = String.valueOf(response.get("challengeId"));
        Long userId = credential == null ? null : user.id();
        Long credentialVersion = credential == null ? null : user.credentialVersion();
        jdbc.update("INSERT INTO opaque_login_challenge " +
            "(challenge_id,user_id,credential_version,expires_at) " +
            "VALUES(?,?,?,DATE_ADD(NOW(),INTERVAL 2 MINUTE))",
            challengeId, userId, credentialVersion);
        String publicKey = credential == null ? callWithoutTransaction(opaque::serverPublicKey)
            : credential.serverStaticPublicKey();
        return Map.of(
            "challengeId", challengeId,
            "clientIdentifier", clientIdentifier,
            "loginResponse", response.get("loginResponse"),
            "serverStaticPublicKey", publicKey);
    }

    @PostMapping("/login/finish")
    public LoginResponse loginFinish(@RequestBody LoginFinish request) {
        if (request == null || request.challengeId() == null ||
            !request.challengeId().matches("[0-9a-fA-F-]{36}")) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "邮箱或密码错误");
        }
        requireProtocolMessage(request.finishLoginRequest(), MAX_OPAQUE_PROTOCOL_MESSAGE_CHARS, "OPAQUE 登录完成消息");

        // Claim and commit the challenge before crossing the process boundary.
        // The Node service also consumes its in-memory state exactly once. Committing
        // first prevents a later Java rollback from making a consumed challenge reusable.
        LoginChallenge challenge = transaction.execute(status -> {
            var rows = jdbc.query("SELECT user_id,credential_version FROM opaque_login_challenge " +
                "WHERE challenge_id=? AND consumed_at IS NULL AND expires_at>NOW() FOR UPDATE",
                (rs, i) -> new LoginChallenge(
                    rs.getObject(1) == null ? null : ((Number) rs.getObject(1)).longValue(),
                    rs.getObject(2) == null ? null : ((Number) rs.getObject(2)).longValue()),
                request.challengeId());
            if (rows.isEmpty()) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "邮箱或密码错误");
            }
            int consumed = jdbc.update("UPDATE opaque_login_challenge SET consumed_at=NOW() " +
                "WHERE challenge_id=? AND consumed_at IS NULL AND expires_at>NOW()", request.challengeId());
            if (consumed != 1) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "邮箱或密码错误");
            }
            return rows.get(0);
        });

        // This call has bounded connect/read timeouts and runs without a DB transaction.
        callWithoutTransaction(() -> { opaque.loginFinish(request.challengeId(), request.finishLoginRequest()); return null; });
        if (challenge.userId() == null) {
            // Unknown accounts use a decoy exchange and never receive a token.
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "邮箱或密码错误");
        }

        // Finalize account-side effects in a new short transaction. If this fails,
        // the consumed challenge stays consumed and the client starts a fresh login.
        return transaction.execute(status -> {
            UserRepository.User user = users.lockById(challenge.userId());
            if (user == null || !"ACTIVE".equals(user.status()) ||
                challenge.credentialVersion() == null ||
                user.credentialVersion() != challenge.credentialVersion()) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "邮箱或密码错误");
            }
            UserRepository.OpaqueCredential credential = users.opaqueCredential(user.id());
            if (credential == null) throw new ResponseStatusException(HttpStatus.UNAUTHORIZED);
            users.loginAt(user.id());
            JsonNode wrapped = parse(credential.wrappedAmkJson());
            String changeTicket = issueCredentialChangeTicket(user);
            return new LoginResponse(tokens.issue(user), tokens.ttl(),
                AuthService.profile(user), wrapped, credential.serverStaticPublicKey(), changeTicket);
        });
    }

    /**
     * Starts a password change after a fresh OPAQUE login.
     *
     * The client creates a new OPAQUE registration request with the new
     * password. The server reuses the account's immutable OPAQUE identifier;
     * it never receives the password or the OPAQUE export key.
     */
    @PostMapping("/credential/change/start")
    public Map<String, Object> credentialChangeStart(
            @RequestBody CredentialChangeStart request,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = requireRecentAuthentication(jwt);
        if (request == null) throw new BadRequest("密码修改请求无效");
        requireProtocolMessage(request.registrationRequest(), MAX_OPAQUE_PROTOCOL_MESSAGE_CHARS, "OPAQUE 新密码注册请求");
        String ticketHash = hashCredentialChangeTicket(request.credentialChangeTicket());

        // Validate the ticket and capture immutable account state in a short transaction.
        CredentialChangeStartContext context = transaction.execute(status -> {
            UserRepository.User user = users.lockById(userId);
            if (user == null || !"ACTIVE".equals(user.status())) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "登录已失效");
            }
            UserRepository.OpaqueCredential credential = users.opaqueCredential(userId);
            if (credential == null) {
                throw new ResponseStatusException(HttpStatus.CONFLICT, "账号缺少 OPAQUE 凭据，无法修改密码");
            }
            var ticketRows = jdbc.query(
                "SELECT credential_version,expires_at,consumed_at " +
                "FROM opaque_credential_change_ticket WHERE ticket_hash=? AND user_id=? FOR UPDATE",
                (rs, i) -> new Object[] { rs.getLong(1), rs.getTimestamp(2), rs.getTimestamp(3) },
                ticketHash, userId);
            if (ticketRows.isEmpty()) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                    "当前密码验证已过期，请重新输入当前密码");
            }
            Object[] ticket = ticketRows.get(0);
            if (ticket[2] != null || ticket[1] == null ||
                !((Timestamp) ticket[1]).toInstant().isAfter(Instant.now())) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                    "当前密码验证已过期，请重新输入当前密码");
            }
            if (((Number) ticket[0]).longValue() != user.credentialVersion()) {
                throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "账号凭据已发生变化，请重新登录");
            }
            return new CredentialChangeStartContext(credential.opaqueUserIdentifier(),
                user.credentialVersion(), credential.serverStaticPublicKey(), ticketHash);
        });

        // Both OPAQUE calls happen outside database transactions.
        String expectedPublicKey = callWithoutTransaction(opaque::serverPublicKey);
        if (!expectedPublicKey.equals(context.serverStaticPublicKey())) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                "OPAQUE 服务端公钥与账号记录不一致，已拒绝修改");
        }
        Map<String, Object> response = callWithoutTransaction(() -> opaque.registrationStart(
            context.opaqueUserIdentifier(), request.registrationRequest()));
        String responsePublicKey = String.valueOf(response.get("serverStaticPublicKey"));
        if (!expectedPublicKey.equals(responsePublicKey)) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                "OPAQUE 服务端公钥不一致，已拒绝修改");
        }

        String challengeId = UUID.randomUUID().toString();
        transaction.execute(status -> {
            UserRepository.User user = users.lockById(userId);
            UserRepository.OpaqueCredential credential = users.opaqueCredential(userId);
            if (user == null || !"ACTIVE".equals(user.status()) || credential == null ||
                user.credentialVersion() != context.credentialVersion() ||
                !credential.opaqueUserIdentifier().equals(context.opaqueUserIdentifier()) ||
                !expectedPublicKey.equals(credential.serverStaticPublicKey())) {
                throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "账号凭据已发生变化，请重新登录后再修改密码");
            }

            Timestamp now = Timestamp.from(Instant.now());
            Timestamp oldChallengeCutoff = Timestamp.from(now.toInstant().minusSeconds(86400));
            jdbc.update("DELETE FROM opaque_credential_change_challenge WHERE expires_at<? " +
                "OR (consumed_at IS NOT NULL AND created_at<?)", now, oldChallengeCutoff);
            Integer pending = jdbc.queryForObject(
                "SELECT COUNT(*) FROM opaque_credential_change_challenge " +
                "WHERE user_id=? AND consumed_at IS NULL AND expires_at>?",
                Integer.class, userId, now);
            if (pending != null && pending >= 3) {
                throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS,
                    "密码修改请求过于频繁，请稍后再试");
            }

            var ticketRows = jdbc.query(
                "SELECT credential_version,expires_at,consumed_at " +
                "FROM opaque_credential_change_ticket WHERE ticket_hash=? AND user_id=? FOR UPDATE",
                (rs, i) -> new Object[] { rs.getLong(1), rs.getTimestamp(2), rs.getTimestamp(3) },
                context.ticketHash(), userId);
            if (ticketRows.isEmpty()) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                    "当前密码验证已过期，请重新输入当前密码");
            }
            Object[] ticket = ticketRows.get(0);
            if (ticket[2] != null || ticket[1] == null ||
                !((Timestamp) ticket[1]).toInstant().isAfter(Instant.now()) ||
                ((Number) ticket[0]).longValue() != user.credentialVersion()) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                    "当前密码验证已使用或过期，请重新输入当前密码");
            }

            jdbc.update("INSERT INTO opaque_credential_change_challenge " +
                "(challenge_id,user_id,opaque_user_identifier,credential_version," +
                "server_static_public_key,expires_at) VALUES(?,?,?,?,?,?)",
                challengeId, userId, context.opaqueUserIdentifier(),
                context.credentialVersion(), expectedPublicKey,
                Timestamp.from(Instant.now().plusSeconds(300)));
            int ticketConsumed = jdbc.update(
                "UPDATE opaque_credential_change_ticket SET consumed_at=? " +
                "WHERE ticket_hash=? AND user_id=? AND consumed_at IS NULL AND expires_at>NOW()",
                Timestamp.from(Instant.now()), context.ticketHash(), userId);
            if (ticketConsumed != 1) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                    "当前密码验证已使用，请重新输入当前密码");
            }
            return null;
        });

        return Map.of(
            "challengeId", challengeId,
            "clientIdentifier", context.opaqueUserIdentifier(),
            "registrationResponse", response.get("registrationResponse"),
            "serverStaticPublicKey", expectedPublicKey);
    }

    /**
     * Atomically replaces the OPAQUE registration record and AMK envelope.
     * The AMK itself is unchanged; only its wrapping key has changed.
     */
    @PostMapping("/credential/change/finish")
    public CredentialChangeResponse credentialChangeFinish(
            @RequestBody CredentialChangeFinish request,
            @AuthenticationPrincipal Jwt jwt) {
        long userId = requireRecentAuthentication(jwt);
        if (request == null || request.challengeId() == null ||
            !request.challengeId().matches("[0-9a-fA-F-]{36}")) {
            throw new BadRequest("密码修改挑战无效或已过期");
        }
        requireProtocolMessage(request.registrationRecord(), MAX_OPAQUE_PROTOCOL_MESSAGE_CHARS, "OPAQUE 新注册凭据");
        validateWrappedAmk(request.wrappedAmk());

        // Cheap preflight avoids an internal HTTP call for random/foreign challenge IDs.
        var previewRows = jdbc.query(
            "SELECT user_id,expires_at,consumed_at FROM opaque_credential_change_challenge WHERE challenge_id=?",
            (rs, i) -> new Object[] { rs.getLong(1), rs.getTimestamp(2), rs.getTimestamp(3) },
            request.challengeId());
        if (previewRows.isEmpty()) throw new BadRequest("密码修改挑战无效或已过期");
        Object[] preview = previewRows.get(0);
        if (((Number) preview[0]).longValue() != userId) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "密码修改挑战不属于当前账号");
        }
        if (preview[2] != null || preview[1] == null ||
            !((Timestamp) preview[1]).toInstant().isAfter(Instant.now())) {
            throw new BadRequest("密码修改挑战无效或已过期");
        }

        // The current OPAQUE key is fetched before opening the write transaction.
        String expectedPublicKey = callWithoutTransaction(opaque::serverPublicKey);
        return transaction.execute(status -> {
            var challenges = jdbc.query(
                "SELECT user_id,opaque_user_identifier,credential_version," +
                "server_static_public_key,expires_at,consumed_at " +
                "FROM opaque_credential_change_challenge WHERE challenge_id=? FOR UPDATE",
                (rs, i) -> new CredentialChangeChallenge(
                    rs.getLong(1), rs.getString(2), rs.getLong(3), rs.getString(4),
                    rs.getTimestamp(5), rs.getTimestamp(6)),
                request.challengeId());
            if (challenges.isEmpty()) {
                throw new BadRequest("密码修改挑战无效或已过期");
            }
            CredentialChangeChallenge challenge = challenges.get(0);
            if (challenge.userId() != userId) {
                throw new ResponseStatusException(HttpStatus.FORBIDDEN, "密码修改挑战不属于当前账号");
            }
            if (challenge.consumedAt() != null || challenge.expiresAt() == null ||
                !challenge.expiresAt().toInstant().isAfter(Instant.now())) {
                throw new BadRequest("密码修改挑战无效或已过期");
            }

            UserRepository.User user = users.lockById(userId);
            if (user == null || !"ACTIVE".equals(user.status())) {
                throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "登录已失效");
            }
            if (user.credentialVersion() != challenge.credentialVersion()) {
                throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "账号凭据已发生变化，请重新登录后再修改密码");
            }

            UserRepository.OpaqueCredential credential = users.opaqueCredentialForUpdate(userId);
            if (credential == null ||
                !credential.opaqueUserIdentifier().equals(challenge.opaqueUserIdentifier())) {
                throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "账号 OPAQUE 标识已变化，请重新登录");
            }
            if (!expectedPublicKey.equals(challenge.serverStaticPublicKey()) ||
                !expectedPublicKey.equals(credential.serverStaticPublicKey()) ||
                !expectedPublicKey.equals(request.serverStaticPublicKey())) {
                throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "OPAQUE 服务端公钥不匹配，已拒绝修改");
            }

            int changed = users.replaceOpaqueCredentialAndRevoke(
                userId, challenge.opaqueUserIdentifier(), request.registrationRecord(),
                request.wrappedAmk().toString(), expectedPublicKey);
            if (changed != 1) {
                throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "账号凭据已发生变化，请重新登录后再修改密码");
            }
            Timestamp completedAt = Timestamp.from(Instant.now());
            jdbc.update("UPDATE opaque_credential_change_challenge SET consumed_at=? " +
                "WHERE challenge_id=? AND consumed_at IS NULL", completedAt, request.challengeId());
            jdbc.update("UPDATE opaque_credential_change_ticket SET consumed_at=? " +
                "WHERE user_id=? AND consumed_at IS NULL", completedAt, userId);

            UserRepository.User updated = users.byId(userId);
            return new CredentialChangeResponse(tokens.issue(updated), tokens.ttl());
        });
    }

    private String issueCredentialChangeTicket(UserRepository.User user) {
        byte[] bytes = new byte[32];
        random.nextBytes(bytes);
        String ticket = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
        Timestamp now = Timestamp.from(Instant.now());
        Timestamp oldCutoff = Timestamp.from(now.toInstant().minusSeconds(86400));
        jdbc.update("DELETE FROM opaque_credential_change_ticket WHERE expires_at<? " +
            "OR (consumed_at IS NOT NULL AND created_at<?)", now, oldCutoff);
        jdbc.update("INSERT INTO opaque_credential_change_ticket " +
            "(ticket_hash,user_id,credential_version,expires_at) VALUES(?,?,?,?)",
            hashCredentialChangeTicket(ticket), user.id(), user.credentialVersion(),
            Timestamp.from(now.toInstant().plusSeconds(300)));
        return ticket;
    }

    private String hashCredentialChangeTicket(String ticket) {
        if (ticket == null || !ticket.matches("[A-Za-z0-9_-]{43}")) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                "当前密码验证无效，请重新输入当前密码");
        }
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256")
                .digest(ticket.getBytes(StandardCharsets.US_ASCII));
            return HexFormat.of().formatHex(digest);
        } catch (Exception error) {
            throw new IllegalStateException("无法验证密码修改授权", error);
        }
    }

    private long requireRecentAuthentication(Jwt jwt) {
        if (jwt == null || jwt.getIssuedAt() == null) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "请重新输入当前密码");
        }
        Instant issuedAt = jwt.getIssuedAt();
        Instant now = Instant.now();
        if (issuedAt.isBefore(now.minusSeconds(300)) ||
            issuedAt.isAfter(now.plusSeconds(30))) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                "请重新输入当前密码后再修改密码");
        }
        try {
            return Long.parseLong(jwt.getSubject());
        } catch (RuntimeException error) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "登录已失效");
        }
    }

    private <T> T callWithoutTransaction(Supplier<T> operation) {
        return nonTransactional.execute(status -> operation.get());
    }

    private void requireProtocolMessage(String value, int max, String label) {
        if (value == null || value.isBlank() || value.length() > max) {
            throw new BadRequest(label + "无效");
        }
    }

    private void validateWrappedAmk(JsonNode node) {
        if (node == null || !node.isObject() || node.toString().length() > 4096 ||
            node.size() != 7 || node.path("version").asInt(-1) != 2 ||
            !"hkdf-sha256".equals(node.path("kdf").asText()) ||
            !"aes-256-gcm".equals(node.path("alg").asText()) ||
            !validB64(node.path("salt").asText(), 16, 16) ||
            !validB64(node.path("nonce").asText(), 12, 12) ||
            !validB64(node.path("ciphertext").asText(), 32, 32) ||
            !validB64(node.path("tag").asText(), 16, 16)) {
            throw new BadRequest("账号主密钥包装信封无效");
        }
    }

    private boolean validB64(String value, int min, int max) {
        try {
            int length = Base64.getDecoder().decode(value).length;
            return length >= min && length <= max;
        } catch (Exception error) { return false; }
    }

    private JsonNode parse(String value) {
        try { return mapper.readTree(value); }
        catch (Exception error) {
            throw new ResponseStatusException(HttpStatus.INTERNAL_SERVER_ERROR,
                "账号主密钥包装记录损坏");
        }
    }
}
