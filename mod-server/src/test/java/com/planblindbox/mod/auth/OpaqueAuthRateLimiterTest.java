package com.planblindbox.mod.auth;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

import org.h2.jdbcx.JdbcDataSource;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.server.ResponseStatusException;

class OpaqueAuthRateLimiterTest {
    private JdbcTemplate jdbc;

    @BeforeEach
    void setUp() {
        JdbcDataSource dataSource = new JdbcDataSource();
        dataSource.setURL("jdbc:h2:mem:opaque_rate_" + System.nanoTime()
            + ";MODE=MySQL;DB_CLOSE_DELAY=-1;DATABASE_TO_LOWER=TRUE");
        dataSource.setUser("sa");
        jdbc = new JdbcTemplate(dataSource);
        jdbc.execute("""
            CREATE TABLE opaque_auth_rate_limit (
              rate_key CHAR(64) NOT NULL,
              bucket_start BIGINT NOT NULL,
              hits INT NOT NULL DEFAULT 0,
              PRIMARY KEY (rate_key, bucket_start)
            )
            """);
    }

    @Test
    void loginEmailLimitAppliesAcrossDifferentIps() {
        OpaqueAuthRateLimiter limiter = new OpaqueAuthRateLimiter(jdbc, 100, 2, 100, 100);

        limiter.checkLoginStart("person@example.com", "192.0.2.1");
        limiter.checkLoginStart("person@example.com", "192.0.2.2");
        ResponseStatusException error = assertThrows(ResponseStatusException.class,
            () -> limiter.checkLoginStart("person@example.com", "192.0.2.3"));

        assertEquals(HttpStatus.TOO_MANY_REQUESTS, error.getStatusCode());
    }

    @Test
    void loginIpLimitAppliesAcrossDifferentEmails() {
        OpaqueAuthRateLimiter limiter = new OpaqueAuthRateLimiter(jdbc, 2, 100, 100, 100);

        limiter.checkLoginStart("one@example.com", "192.0.2.10");
        limiter.checkLoginStart("two@example.com", "192.0.2.10");
        ResponseStatusException error = assertThrows(ResponseStatusException.class,
            () -> limiter.checkLoginStart("three@example.com", "192.0.2.10"));

        assertEquals(HttpStatus.TOO_MANY_REQUESTS, error.getStatusCode());
    }

    @Test
    void registrationHasSeparateIpAndEmailBudgets() {
        OpaqueAuthRateLimiter limiter = new OpaqueAuthRateLimiter(jdbc, 100, 100, 1, 1);

        limiter.checkRegistrationStart("new@example.com", "192.0.2.20");
        ResponseStatusException sameEmail = assertThrows(ResponseStatusException.class,
            () -> limiter.checkRegistrationStart("new@example.com", "192.0.2.21"));
        assertEquals(HttpStatus.TOO_MANY_REQUESTS, sameEmail.getStatusCode());

        limiter.checkRegistrationStart("other@example.com", "192.0.2.22");
        ResponseStatusException sameIp = assertThrows(ResponseStatusException.class,
            () -> limiter.checkRegistrationStart("third@example.com", "192.0.2.22"));
        assertEquals(HttpStatus.TOO_MANY_REQUESTS, sameIp.getStatusCode());
    }
}
