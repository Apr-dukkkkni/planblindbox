package com.planblindbox.mod.api;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.nio.charset.StandardCharsets;
import java.util.concurrent.atomic.AtomicBoolean;
import jakarta.servlet.http.HttpServletRequest;
import org.junit.jupiter.api.Test;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;

class JsonRequestBodyLimitFilterTest {
    @Test
    void rejectsJsonBodyLargerThanConfiguredLimit() throws Exception {
        JsonRequestBodyLimitFilter filter = new JsonRequestBodyLimitFilter(1024);
        MockHttpServletRequest request = new MockHttpServletRequest("POST", "/api/v2/auth/login/start");
        request.setContentType("application/json");
        request.setContent(new byte[1025]);
        MockHttpServletResponse response = new MockHttpServletResponse();
        AtomicBoolean chainCalled = new AtomicBoolean(false);

        filter.doFilter(request, response, (req, res) -> chainCalled.set(true));

        assertEquals(413, response.getStatus());
        assertFalse(chainCalled.get());
        assertTrue(response.getContentAsString().contains("PAYLOAD_TOO_LARGE"));
    }

    @Test
    void allowsJsonBodyWithinConfiguredLimitAndReplaysItToController() throws Exception {
        JsonRequestBodyLimitFilter filter = new JsonRequestBodyLimitFilter(1024);
        byte[] expected = "{\"ok\":true}".getBytes(StandardCharsets.UTF_8);
        MockHttpServletRequest request = new MockHttpServletRequest("POST", "/api/v2/auth/login/start");
        request.setContentType("application/json");
        request.setContent(expected);
        MockHttpServletResponse response = new MockHttpServletResponse();
        AtomicBoolean chainCalled = new AtomicBoolean(false);

        filter.doFilter(request, response, (req, res) -> {
            chainCalled.set(true);
            assertEquals(new String(expected, StandardCharsets.UTF_8),
                new String(((HttpServletRequest) req).getInputStream().readAllBytes(), StandardCharsets.UTF_8));
        });

        assertEquals(200, response.getStatus());
        assertTrue(chainCalled.get());
    }
}
