package com.planblindbox.mod;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;

import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.Signature;
import java.util.Base64;
import java.util.HexFormat;
import java.security.MessageDigest;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.jwt;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest
@AutoConfigureMockMvc
class PublisherOwnershipIntegrationTest {
    private static final long OWNER_A = 998877661L;
    private static final long OWNER_B = 998877662L;
    private static final String MOD_ID = "com.example.publisherowned";

    @Autowired MockMvc mvc;
    @Autowired com.planblindbox.mod.service.PublisherSigningKeyService signingKeys;
    @Autowired JdbcTemplate jdbc;

    private KeyPair ownerKeyPair;
    private String ownerPublisherId;
    private String ownerKeyId;
    private String signedManifest;
    private String signatureBase64;

    @BeforeEach
    void setUp() throws Exception {
        jdbc.update("DELETE FROM mod_download_outbox WHERE mod_id=?", MOD_ID);
        jdbc.update("DELETE FROM mod_download_events WHERE mod_id=?", MOD_ID);
        jdbc.update("DELETE FROM mod_versions WHERE mod_id=?", MOD_ID);
        jdbc.update("DELETE FROM mod_packages WHERE mod_id=?", MOD_ID);
        jdbc.update("DELETE FROM mod_publisher_signing_key_audit WHERE publisher_id IN " +
                "(SELECT publisher_id FROM mod_publishers WHERE owner_user_id IN (?,?))", OWNER_A, OWNER_B);
        jdbc.update("DELETE FROM mod_publisher_signing_key WHERE publisher_id IN " +
                "(SELECT publisher_id FROM mod_publishers WHERE owner_user_id IN (?,?))", OWNER_A, OWNER_B);
        jdbc.update("DELETE FROM mod_publishers WHERE owner_user_id IN (?,?)", OWNER_A, OWNER_B);
        jdbc.update("DELETE FROM community_user WHERE user_id IN (?,?)", OWNER_A, OWNER_B);
        jdbc.update("""
                INSERT INTO community_user(user_id,username,email,gender,status,credential_version)
                VALUES (?,?,?,?,'ACTIVE',0),(?,?,?,?,'ACTIVE',0)
                """, OWNER_A, "publisher-owner-a", "publisher-owner-a@example.invalid", "unspecified",
                OWNER_B, "publisher-owner-b", "publisher-owner-b@example.invalid", "unspecified");

        mvc.perform(post("/api/v1/me/publisher")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_A))))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"displayName\":\"Owner A\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.registered").value(true));
        ownerPublisherId = jdbc.queryForObject(
                "SELECT publisher_id FROM mod_publishers WHERE owner_user_id=?", String.class, OWNER_A);

        KeyPairGenerator generator = KeyPairGenerator.getInstance("Ed25519");
        ownerKeyPair = generator.generateKeyPair();
        byte[] publicKey = ownerKeyPair.getPublic().getEncoded();
        ownerKeyId = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(publicKey));
        mvc.perform(post("/api/v1/me/publisher/keys")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_A))))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"publicKeyBase64\":\"" + Base64.getEncoder().encodeToString(publicKey) + "\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.publisherId").value(ownerPublisherId));

        signedManifest = """
                {"manifestVersion":1,"id":"com.example.publisherowned","version":"1.0.0",
                 "name":{"zh-CN":"Publisher 所有权测试"},"description":"owner-only publish integration test",
                 "publisher":{"id":"%s"},"type":"content","contentKind":"task_template",
                 "runtime":{"type":"declarative","apiVersion":"1","entrypoint":"content/task-templates.json"},
                 "compatibility":{"hostApi":"^1.0.0","platforms":["android"]},
                 "ui":{"allowedModes":["modal"],"defaultMode":"modal"},
                 "storage":{"local":{"enabled":false,"quotaMiB":0,"persistent":false}},
                 "permissions":[{"capability":"host.tasks.create","required":true,"reason":"用户选择模板后创建任务"}],
                 "dependencies":[],"assets":{}}
                """.formatted(ownerPublisherId);
        Signature signer = Signature.getInstance("Ed25519");
        signer.initSign(ownerKeyPair.getPrivate());
        signer.update(signedManifest.getBytes(java.nio.charset.StandardCharsets.UTF_8));
        signatureBase64 = Base64.getEncoder().encodeToString(signer.sign());
    }

    @Test
    void ownerCanCreatePublisherEnrollKeyAndPublishOnlyOwnMod() throws Exception {
        mvc.perform(get("/api/v1/me/publisher")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_A)))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.publisherId").value(ownerPublisherId));
        mvc.perform(get("/api/v1/me/publisher/keys")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_A)))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].keyId").value(ownerKeyId));

        mvc.perform(post("/api/v1/me/publisher/mods")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_A))))
                        .header("X-Publisher-Key-Id", ownerKeyId)
                        .header("X-Publisher-Signature", signatureBase64)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(signedManifest))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.id").value(MOD_ID))
                .andExpect(jsonPath("$.status").value("DRAFT"));

        mvc.perform(get("/api/v1/me/publisher/mods")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_A)))))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].id").value(MOD_ID))
                .andExpect(jsonPath("$[0].enabled").value(false));

        mvc.perform(get("/api/v1/mods/{id}", MOD_ID))
                .andExpect(status().isNotFound());

        mvc.perform(get("/api/v1/me/publisher/mods")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_B)))))
                .andExpect(status().isOk())
                .andExpect(content().json("[]"));

        mvc.perform(post("/api/v1/me/publisher")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_B))))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"displayName\":\"Owner B\"}"))
                .andExpect(status().isOk());

        mvc.perform(post("/api/v1/me/publisher/mods")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_B))))
                        .header("X-Publisher-Key-Id", ownerKeyId)
                        .header("X-Publisher-Signature", signatureBase64)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(signedManifest))
                .andExpect(status().isForbidden());

        mvc.perform(delete("/api/v1/me/publisher/keys/{keyId}", ownerKeyId)
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_B)))))
                .andExpect(status().isNotFound());
    }

    @Test
    void accountCannotCreateSecondPublisher() throws Exception {
        mvc.perform(post("/api/v1/me/publisher")
                        .with(jwt().jwt(token -> token.subject(Long.toString(OWNER_A))))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"displayName\":\"Another Publisher\"}"))
                .andExpect(status().isConflict());
    }

    private String sign(String raw) throws Exception {
        Signature signer = Signature.getInstance("Ed25519");
        signer.initSign(ownerKeyPair.getPrivate());
        signer.update(raw.getBytes(java.nio.charset.StandardCharsets.UTF_8));
        return Base64.getEncoder().encodeToString(signer.sign());
    }

    private void publishAsAdmin(String raw) throws Exception {
        mvc.perform(post("/api/v1/admin/mods/publish")
                        .header("Authorization", "Bearer test-only-token")
                        .header("X-Publisher-Key-Id", ownerKeyId)
                        .header("X-Publisher-Signature", sign(raw))
                        .contentType(MediaType.APPLICATION_JSON).content(raw))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("PUBLISHED"));
    }

    private void submitDraft(String raw) throws Exception {
        mvc.perform(post("/api/v1/me/publisher/mods")
                        .with(jwt().jwt(t -> t.subject(Long.toString(OWNER_A))))
                        .header("X-Publisher-Key-Id", ownerKeyId)
                        .header("X-Publisher-Signature", sign(raw))
                        .contentType(MediaType.APPLICATION_JSON).content(raw))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value("DRAFT"));
    }

    @Test void aDraftCannotBeExposedByTogglingVisibility() throws Exception {
        submitDraft(signedManifest);
        mvc.perform(patch("/api/v1/admin/mods/{id}/visibility", MOD_ID)
                        .header("Authorization", "Bearer test-only-token")
                        .contentType(MediaType.APPLICATION_JSON).content("{\"enabled\":true}"))
                .andExpect(status().isConflict());
        mvc.perform(get("/api/v1/mods/{id}/versions/1.0.0/manifest", MOD_ID))
                .andExpect(status().isNotFound());
        publishAsAdmin(signedManifest);
        mvc.perform(get("/api/v1/mods/{id}", MOD_ID))
                .andExpect(status().isOk()).andExpect(jsonPath("$.versions.length()").value(1));
    }

    @Test void pendingUpdateKeepsOnlyTheReviewedReleasePublic() throws Exception {
        publishAsAdmin(signedManifest);
        String next = signedManifest.replaceFirst("1[.]0[.]0", "1.1.0")
                .replace("Publisher 所有权测试", "新版草稿");
        submitDraft(next);
        mvc.perform(get("/api/v1/mods/{id}", MOD_ID))
                .andExpect(status().isOk()).andExpect(jsonPath("$.name").value("Publisher 所有权测试"))
                .andExpect(jsonPath("$.versions.length()").value(1))
                .andExpect(jsonPath("$.versions[0].version").value("1.0.0"));
        mvc.perform(get("/api/v1/me/publisher/mods")
                        .with(jwt().jwt(t -> t.subject(Long.toString(OWNER_A)))))
                .andExpect(jsonPath("$[0].draftVersion").value("1.1.0"));
        mvc.perform(get("/api/v1/mods/{id}/versions/1.0.0/manifest", MOD_ID))
                .andExpect(status().isOk()).andExpect(content().bytes(signedManifest.getBytes(java.nio.charset.StandardCharsets.UTF_8)));
        mvc.perform(get("/api/v1/mods/{id}/versions/1.1.0/manifest", MOD_ID))
                .andExpect(status().isNotFound());
        mvc.perform(post("/api/v1/mods/{id}/versions/1.1.0/download", MOD_ID)
                        .with(jwt().jwt(t -> t.subject(Long.toString(OWNER_A))))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"requestId\":\"4907f5f7-f27a-45fd-989e-866060a79a89\"}"))
                .andExpect(status().isNotFound());
        assertThat(jdbc.queryForObject("SELECT COUNT(*) FROM mod_download_events WHERE mod_id=?",
                Integer.class, MOD_ID)).isZero();
        publishAsAdmin(next);
        mvc.perform(get("/api/v1/mods/{id}", MOD_ID))
                .andExpect(status().isOk()).andExpect(jsonPath("$.name").value("新版草稿"))
                .andExpect(jsonPath("$.versions.length()").value(2));
        assertThat(jdbc.queryForObject("SELECT COUNT(*) FROM mod_drafts WHERE mod_id=?",
                Integer.class, MOD_ID)).isZero();
    }

    @Test void legacyDisplayNameNeverTruncatesTheActualPublisherId() throws Exception {
        String prefix = "com.p" + java.util.UUID.randomUUID().toString().replace("-", "") + "x".repeat(23);
        for (String id : java.util.List.of(prefix + "a", prefix + "b".repeat(40))) {
            var key = KeyPairGenerator.getInstance("Ed25519").generateKeyPair().getPublic();
            signingKeys.enroll(id, Base64.getEncoder().encodeToString(key.getEncoded()), "test");
            assertThat(jdbc.queryForObject("SELECT display_name FROM mod_publishers WHERE publisher_id=?",
                    String.class, id)).isEqualTo(prefix);
        }
    }
}
