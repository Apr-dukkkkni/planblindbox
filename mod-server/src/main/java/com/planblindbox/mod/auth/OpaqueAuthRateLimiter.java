package com.planblindbox.mod.auth;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.HexFormat;
import java.util.concurrent.atomic.AtomicLong;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ResponseStatusException;

/**
 * Database-backed fixed-window limits for public OPAQUE registration/login starts.
 * Rate keys are SHA-256 digests so raw email addresses and client IPs are not stored.
 * The current deployment is single-instance; the database counter remains atomic
 * across concurrent requests handled by that instance.
 */
@Component
public class OpaqueAuthRateLimiter {
    private static final long RETENTION_SECONDS = 24 * 60 * 60;

    private final JdbcTemplate jdbc;
    private final int loginIpPerMinute;
    private final int loginEmailPerTenMinutes;
    private final int registrationIpPerHour;
    private final int registrationEmailPerHour;
    private final AtomicLong lastCleanupAt = new AtomicLong();

    public OpaqueAuthRateLimiter(
            JdbcTemplate jdbc,
            @Value("${opaque.rate-limit.login-ip-per-minute:30}") int loginIpPerMinute,
            @Value("${opaque.rate-limit.login-email-per-10-minutes:10}") int loginEmailPerTenMinutes,
            @Value("${opaque.rate-limit.registration-ip-per-hour:30}") int registrationIpPerHour,
            @Value("${opaque.rate-limit.registration-email-per-hour:5}") int registrationEmailPerHour) {
        this.jdbc = jdbc;
        this.loginIpPerMinute = positive(loginIpPerMinute, "login-ip-per-minute");
        this.loginEmailPerTenMinutes = positive(loginEmailPerTenMinutes, "login-email-per-10-minutes");
        this.registrationIpPerHour = positive(registrationIpPerHour, "registration-ip-per-hour");
        this.registrationEmailPerHour = positive(registrationEmailPerHour, "registration-email-per-hour");
    }

    public void checkLoginStart(String email, String remoteAddress) {
        hit("login:ip", normalize(remoteAddress), 60, loginIpPerMinute,
            "登录请求过于频繁，请稍后再试");
        hit("login:email", normalize(email), 600, loginEmailPerTenMinutes,
            "登录请求过于频繁，请稍后再试");
    }

    public void checkRegistrationStart(String email, String remoteAddress) {
        hit("registration:ip", normalize(remoteAddress), 3600, registrationIpPerHour,
            "注册请求过于频繁，请稍后再试");
        hit("registration:email", normalize(email), 3600, registrationEmailPerHour,
            "注册请求过于频繁，请稍后再试");
    }

    private void hit(String scope, String value, long windowSeconds, int limit, String message) {
        long now = Instant.now().getEpochSecond();
        long bucketStart = now - Math.floorMod(now, windowSeconds);
        String rateKey = digest(scope + "\n" + value);

        // The primary key serializes concurrent increments for the same key/window.
        jdbc.update("INSERT INTO opaque_auth_rate_limit(rate_key,bucket_start,hits) VALUES(?,?,1) " +
                "ON DUPLICATE KEY UPDATE hits=hits+1", rateKey, bucketStart);
        Integer hits = jdbc.queryForObject(
                "SELECT hits FROM opaque_auth_rate_limit WHERE rate_key=? AND bucket_start=?",
                Integer.class, rateKey, bucketStart);

        cleanupOccasionally(now);
        if (hits != null && hits > limit) {
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS, message);
        }
    }

    private void cleanupOccasionally(long now) {
        long previous = lastCleanupAt.get();
        if (now - previous < 3600 || !lastCleanupAt.compareAndSet(previous, now)) {
            return;
        }
        jdbc.update("DELETE FROM opaque_auth_rate_limit WHERE bucket_start<?", now - RETENTION_SECONDS);
    }

    private String normalize(String value) {
        return value == null || value.isBlank() ? "unknown" : value.trim().toLowerCase(java.util.Locale.ROOT);
    }

    private int positive(int value, String name) {
        if (value < 1) throw new IllegalArgumentException("OPAQUE rate limit must be positive: " + name);
        return value;
    }

    private String digest(String value) {
        try {
            return HexFormat.of().formatHex(
                    MessageDigest.getInstance("SHA-256").digest(value.getBytes(StandardCharsets.UTF_8)));
        } catch (NoSuchAlgorithmException error) {
            throw new IllegalStateException("JDK does not support SHA-256", error);
        }
    }
}
