package com.planblindbox.mod.api;

import com.planblindbox.mod.domain.BadRequest;
import com.planblindbox.mod.service.ModCatalogService;
import com.planblindbox.mod.service.PublisherService;
import com.planblindbox.mod.service.PublisherSigningKeyService;
import org.springframework.http.MediaType;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Map;

/** Self-service Publisher APIs. All routes require the account JWT. */
@RestController
@RequestMapping("/api/v1/me/publisher")
public class PublisherController {
    private final PublisherService publishers;
    private final PublisherSigningKeyService signingKeys;
    private final ModCatalogService catalog;

    public PublisherController(PublisherService publishers,
            PublisherSigningKeyService signingKeys, ModCatalogService catalog) {
        this.publishers = publishers;
        this.signingKeys = signingKeys;
        this.catalog = catalog;
    }

    public record CreatePublisherRequest(String displayName) {}
    public record EnrollKeyRequest(String publicKeyBase64) {}

    @GetMapping
    public Map<String, Object> mine(@AuthenticationPrincipal Jwt jwt) {
        return publishers.mine(userId(jwt));
    }

    @PostMapping
    public Map<String, Object> create(@AuthenticationPrincipal Jwt jwt,
            @RequestBody CreatePublisherRequest request) {
        if (request == null) throw new BadRequest("请求体不能为空");
        return publishers.create(userId(jwt), request.displayName());
    }

    @GetMapping("/keys")
    public List<Map<String, Object>> keys(@AuthenticationPrincipal Jwt jwt) {
        return signingKeys.listOwnedKeys(userId(jwt));
    }

    @PostMapping("/keys")
    public Map<String, Object> enrollKey(@AuthenticationPrincipal Jwt jwt,
            @RequestBody EnrollKeyRequest request) {
        if (request == null) throw new BadRequest("请求体不能为空");
        return signingKeys.enrollForOwner(userId(jwt), request.publicKeyBase64());
    }

    @DeleteMapping("/keys/{keyId}")
    public Map<String, Object> revokeKey(@AuthenticationPrincipal Jwt jwt,
            @PathVariable String keyId) {
        return signingKeys.revokeForOwner(userId(jwt), keyId);
    }

    @GetMapping("/mods")
    public List<Map<String, Object>> mods(@AuthenticationPrincipal Jwt jwt) {
        return publishers.listOwnedMods(userId(jwt));
    }

    /**
     * Manifest-only publishing is the first-stage owner workflow. ZIP package upload,
     * moderation and binary distribution are implemented in subsequent batches.
     */
    @PostMapping(value = "/mods", consumes = MediaType.APPLICATION_JSON_VALUE)
    public Map<String, String> publish(@AuthenticationPrincipal Jwt jwt,
            @RequestHeader(value = "X-Publisher-Key-Id", required = false) String publisherKeyId,
            @RequestHeader(value = "X-Publisher-Signature", required = false) String publisherSignature,
            @RequestBody byte[] rawBytes) {
        final String raw;
        try {
            raw = StandardCharsets.UTF_8.newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(rawBytes)).toString();
        } catch (CharacterCodingException e) {
            throw new BadRequest("Manifest 必须使用合法 UTF-8 编码");
        }
        return catalog.publishForOwner(raw, publisherKeyId, publisherSignature, userId(jwt));
    }

    private long userId(Jwt jwt) {
        if (jwt == null || jwt.getSubject() == null) {
            throw new org.springframework.web.server.ResponseStatusException(
                    org.springframework.http.HttpStatus.UNAUTHORIZED, "请先登录");
        }
        try {
            return Long.parseLong(jwt.getSubject());
        } catch (NumberFormatException e) {
            throw new org.springframework.web.server.ResponseStatusException(
                    org.springframework.http.HttpStatus.UNAUTHORIZED, "登录身份无效");
        }
    }
}
