package com.planblindbox.mod.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.core.JsonParser;
import com.planblindbox.mod.manifest.ManifestV1Validator;
import com.planblindbox.mod.manifest.SemVerV1;
import com.planblindbox.mod.domain.BadRequest;
import org.springframework.http.HttpStatus;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.dao.PessimisticLockingFailureException;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.jdbc.support.KeyHolder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.regex.Pattern;

@Service
public class ModCatalogService {
    private final JdbcTemplate jdbc;
    private final TransactionTemplate downloadTx;
    private static final int MAX_DOWNLOAD_ATTEMPTS = 3;
    private final ManifestValidator validator;
    private final ManifestV1Validator v1Validator;
    private final ObjectMapper mapper;
    private final PublisherSigningKeyService publisherSigningKeys;
    private static final Pattern MOD_ID = Pattern.compile("^[a-z][a-z0-9]*(\\.[a-z][a-z0-9-]*)+$");
    public ModCatalogService(JdbcTemplate jdbc, ManifestValidator validator,
            ManifestV1Validator v1Validator, ObjectMapper mapper, PublisherSigningKeyService publisherSigningKeys,
            PlatformTransactionManager transactions) {
        this.downloadTx = new TransactionTemplate(transactions);
        this.downloadTx.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
        this.jdbc=jdbc; this.validator=validator; this.v1Validator=v1Validator; this.mapper=mapper;
        this.publisherSigningKeys=publisherSigningKeys;
    }

    private JsonNode validatePublishedManifest(String raw) {
        try (JsonParser parser = mapper.getFactory().createParser(raw)) {
            parser.enable(JsonParser.Feature.STRICT_DUPLICATE_DETECTION);
            JsonNode root = mapper.readTree(parser);
            if (root == null || !root.isObject() || parser.nextToken() != null)
                throw new BadRequest("Manifest 必须是单个 JSON 对象");
            return root.has("manifestVersion") ? v1Validator.validate(raw) : validator.validate(raw);
        } catch (BadRequest e) {
            throw e;
        } catch (Exception e) {
            throw new BadRequest("无效 JSON、重复字段或尾随内容");
        }
    }

    private String displayName(JsonNode manifest) {
        JsonNode name = manifest.path("name");
        if (name.isTextual()) return name.asText();
        if (name.isObject()) {
            for (String locale : List.of("zh-CN", "zh", "en", "en-US")) {
                if (name.path(locale).isTextual()) return name.path(locale).asText();
            }
            var fields = name.fields();
            if (fields.hasNext()) return fields.next().getValue().asText();
        }
        throw new BadRequest("Manifest name 无法转换为市场展示名称");
    }

    private void checkId(String id) {
        if (id == null || id.length()>100 || !MOD_ID.matcher(id).matches()) throw new BadRequest("Mod ID 格式错误");
    }
    private void checkVersion(String version) {
        SemVerV1.validate(version, "version");
    }
    private int compare(String a,String b) {
        return SemVerV1.compare(a, b);
    }

    public List<Map<String,Object>> list(String search,int page,int size) {
        if(page<0 || page>10000 || size<1 || size>50) throw new BadRequest("page 或 size 不合法");
        String q=search==null?"":search.trim();
        if(q.length()>100) throw new BadRequest("搜索词太长");
        return jdbc.queryForList("""
             SELECT p.mod_id AS id, p.name, p.description, p.latest_version AS latestVersion,
             CASE WHEN p.publisher_id IS NULL THEN 'LEGACY' ELSE 'V1' END AS manifestFormat,
               (SELECT COUNT(*) FROM mod_download_events e WHERE e.mod_id=p.mod_id) AS downloads
             FROM mod_packages p WHERE p.enabled=TRUE
               AND (LOCATE(LOWER(?), LOWER(p.mod_id)) > 0 OR LOCATE(LOWER(?), LOWER(p.name)) > 0)
             ORDER BY p.updated_at DESC, p.mod_id ASC LIMIT ? OFFSET ?
             """, q, q, size,page*size);
    }
    public Map<String,Object> detail(String id) {
        checkId(id);
        List<Map<String,Object>> rows=jdbc.queryForList("""
          SELECT p.mod_id AS id,p.name,p.description,p.latest_version AS latestVersion,
             CASE WHEN p.publisher_id IS NULL THEN 'LEGACY' ELSE 'V1' END AS manifestFormat,
           (SELECT COUNT(*) FROM mod_download_events e WHERE e.mod_id=p.mod_id) AS downloads
          FROM mod_packages p WHERE p.mod_id=? AND p.enabled=TRUE
          """,id);
        if(rows.isEmpty()) throw new ResponseStatusException(HttpStatus.NOT_FOUND,"Mod 不存在或已下架");
        Map<String,Object> result = new java.util.LinkedHashMap<>(rows.get(0));
        result.put("versions", jdbc.queryForList("SELECT version, created_at AS publishedAt FROM mod_versions WHERE mod_id=? ORDER BY id DESC",id));
        return result;
    }
    public String manifest(String id,String version) {
        checkId(id); checkVersion(version);
        List<String> list=jdbc.query("""
            SELECT v.manifest_json FROM mod_versions v JOIN mod_packages p ON p.mod_id=v.mod_id
            WHERE v.mod_id=? AND v.version=? AND p.enabled=TRUE
            """,(rs,i)->rs.getString(1),id,version);
        if(list.isEmpty()) throw new ResponseStatusException(HttpStatus.NOT_FOUND,"Mod 版本不存在或已下架");
        return list.get(0);
    }

    public Map<String, String> publisherSignature(String id, String version) {
        checkId(id); checkVersion(version);
        List<Map<String, Object>> rows = jdbc.queryForList(
                """
                SELECT v.publisher_key_id, v.publisher_signature
                FROM mod_versions v JOIN mod_packages p ON p.mod_id=v.mod_id
                WHERE v.mod_id=? AND v.version=? AND p.enabled=TRUE
                """, id, version);
        if (rows.isEmpty()) throw new ResponseStatusException(HttpStatus.NOT_FOUND, "Mod 版本不存在");
        Object keyId = rows.get(0).get("publisher_key_id");
        Object signature = rows.get(0).get("publisher_signature");
        if (keyId == null || signature == null) return Map.of();
        return Map.of("keyId", keyId.toString(), "signature", signature.toString());
    }

    @Transactional
    public Map<String,String> publish(String raw, String publisherKeyId, String publisherSignature) {
        JsonNode manifest = validatePublishedManifest(raw);
        String publisherId = manifest.has("manifestVersion")
                ? manifest.path("publisher").path("id").asText() : null;
        if (publisherId != null) {
            publisherSigningKeys.verifyManifest(publisherId, publisherKeyId, publisherSignature, raw);
        }
        return saveManifest(manifest, raw, publisherKeyId, publisherSignature,
                publisherId, true);
    }

    /** Publish a signed Manifest V1 only when the authenticated account owns its Publisher. */
    @Transactional
    public Map<String,String> publishForOwner(String raw, String publisherKeyId,
            String publisherSignature, long ownerUserId) {
        JsonNode manifest = validatePublishedManifest(raw);
        if (!manifest.has("manifestVersion")) {
            throw new BadRequest("Publisher 自助发布必须使用 Manifest V1");
        }
        String publisherId = manifest.path("publisher").path("id").asText();
        List<String> owned = jdbc.query("""
                SELECT publisher_id FROM mod_publishers
                WHERE owner_user_id=? AND status='ACTIVE'
                """, (rs, row) -> rs.getString(1), ownerUserId);
        if (owned.isEmpty()) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "请先创建 Publisher");
        }
        if (!publisherId.equals(owned.get(0))) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Manifest Publisher 不属于当前账号");
        }
        publisherSigningKeys.verifyManifest(publisherId, publisherKeyId, publisherSignature, raw);
        return saveManifest(manifest, raw, publisherKeyId, publisherSignature,
                publisherId, false);
    }

    private Map<String,String> saveManifest(JsonNode manifest, String raw,
            String publisherKeyId, String publisherSignature, String publisherId,
            boolean adminPublish) {
        String id=manifest.get("id").asText(), version=manifest.get("version").asText();
        String name=displayName(manifest), desc=manifest.has("description")?manifest.get("description").asText():"";
        if (desc.length() > 300) desc = desc.substring(0, 300);
        // The package row serializes owner submissions and admin publication.
        var found = jdbc.queryForList("""
                SELECT latest_version, publisher_id FROM mod_packages WHERE mod_id=? FOR UPDATE
                """, id);
        if (found.isEmpty()) {
            jdbc.update("""
                    INSERT INTO mod_packages(mod_id,name,description,publisher_id,latest_version,enabled)
                    VALUES (?,?,?,?,?,?)
                    """, id, name, desc, publisherId, version, adminPublish);
        } else {
            String currentPublisher = (String) found.get(0).get("publisher_id");
            if (currentPublisher == null && publisherId != null) {
                if (!adminPublish) {
                    throw new ResponseStatusException(HttpStatus.CONFLICT,
                            "该 MOD 属于历史未绑定记录，不能通过普通 Publisher 发布接口认领");
                }
                jdbc.update("UPDATE mod_packages SET publisher_id=? WHERE mod_id=?", publisherId, id);
            } else if (!java.util.Objects.equals(currentPublisher, publisherId)) {
                throw new ResponseStatusException(HttpStatus.CONFLICT, "该 MOD 已绑定其他 Publisher");
            }
        }

        // Locking reads here also see a release committed while signature verification ran.
        boolean released = !found.isEmpty() && !jdbc.queryForList(
                "SELECT id FROM mod_versions WHERE mod_id=? LIMIT 1 FOR UPDATE", id).isEmpty();
        if (released && compare(version, (String) found.get(0).get("latest_version")) <= 0) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "版本必须高于已发布版本");
        }
        var drafts = jdbc.queryForList(
                "SELECT version, manifest_json FROM mod_drafts WHERE mod_id=? FOR UPDATE", id);
        if (!adminPublish) {
            if (drafts.isEmpty()) {
                jdbc.update("""
                        INSERT INTO mod_drafts(mod_id,version,manifest_json,publisher_key_id,publisher_signature)
                        VALUES (?,?,?,?,?)
                        """, id, version, raw, publisherKeyId, publisherSignature);
            } else {
                if (compare(version, (String) drafts.get(0).get("version")) <= 0) {
                    throw new ResponseStatusException(HttpStatus.CONFLICT, "版本必须高于已有草稿");
                }
                jdbc.update("""
                        UPDATE mod_drafts SET version=?, manifest_json=?, publisher_key_id=?,
                            publisher_signature=?, updated_at=CURRENT_TIMESTAMP WHERE mod_id=?
                        """, version, raw, publisherKeyId, publisherSignature, id);
            }
            if (!released && !found.isEmpty()) {
                jdbc.update("""
                        UPDATE mod_packages SET name=?,description=?,latest_version=?,updated_at=CURRENT_TIMESTAMP
                        WHERE mod_id=?
                        """, name, desc, version, id);
            }
            return Map.of("id", id, "version", version, "status", "DRAFT");
        }

        if (!drafts.isEmpty()) {
            String draftVersion = (String) drafts.get(0).get("version");
            if (version.equals(draftVersion) && !raw.equals(drafts.get(0).get("manifest_json"))) {
                throw new ResponseStatusException(HttpStatus.CONFLICT, "同版本发布内容与草稿不一致");
            }
            if (compare(version, draftVersion) >= 0) {
                jdbc.update("DELETE FROM mod_drafts WHERE mod_id=?", id);
            }
        }
        if (!found.isEmpty()) {
            // Only first publication makes a draft-only package visible. An admin
            // takedown on an existing release survives subsequent version changes.
            jdbc.update("""
                    UPDATE mod_packages SET name=?,description=?,latest_version=?,
                        enabled=CASE WHEN ? THEN enabled ELSE TRUE END,updated_at=CURRENT_TIMESTAMP
                    WHERE mod_id=?
                    """, name, desc, version, released, id);
        }
        jdbc.update("""
                INSERT INTO mod_versions(mod_id,version,manifest_json,publisher_id,publisher_key_id,publisher_signature)
                VALUES (?,?,?,?,?,?)
                """, id, version, raw, publisherId, publisherId == null ? null : publisherKeyId,
                publisherId == null ? null : publisherSignature);
        return Map.of("id", id, "version", version, "status", "PUBLISHED");
    }

    public Map<String,Object> download(String id, String version, String requestId) {
        checkId(id);
        checkVersion(version);
        final String normalized;
        try {
            normalized = UUID.fromString(requestId).toString();
        } catch (IllegalArgumentException | NullPointerException invalid) {
            throw new BadRequest("requestId 必须是 UUID");
        }
        for (int attempt = 1; ; attempt++) {
            try {
                try {
                    return downloadTx.execute(status -> recordDownload(id, version, normalized));
                } catch (DuplicateKeyException duplicate) {
                    // The failed INSERT has rolled back, releasing its shared unique-key lock.
                    // A new transaction sees the winner even at MySQL REPEATABLE READ.
                    return downloadTx.execute(status -> replayDownload(id, version, normalized, duplicate));
                }
            } catch (PessimisticLockingFailureException contention) {
                if (attempt >= MAX_DOWNLOAD_ATTEMPTS) {
                    throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                            "下载请求繁忙，请使用原 requestId 重试", contention);
                }
            }
        }
    }

    private Map<String,Object> recordDownload(String id, String version, String requestId) {
        String json = manifest(id, version);
        KeyHolder keys = new GeneratedKeyHolder();
        jdbc.update(connection -> {
            var statement = connection.prepareStatement(
                    "INSERT INTO mod_download_events(request_id,mod_id,version) VALUES (?,?,?)",
                    new String[] {"id"});
            statement.setString(1, requestId);
            statement.setString(2, id);
            statement.setString(3, version);
            return statement;
        }, keys);
        Number eventId = keys.getKey();
        if (eventId == null) throw new IllegalStateException("缺少下载事件主键");
        jdbc.update("INSERT INTO mod_download_outbox(download_event_id,mod_id) VALUES (?,?)",
                eventId.longValue(), id);
        return downloadResponse(id, version, requestId, json, true);
    }

    private Map<String,Object> replayDownload(String id, String version, String requestId,
                                              DuplicateKeyException duplicate) {
        var existing = jdbc.queryForList(
                "SELECT mod_id, version FROM mod_download_events WHERE request_id=?", requestId);
        if (existing.isEmpty()) throw duplicate;
        if (!id.equals(existing.get(0).get("mod_id")) || !version.equals(existing.get(0).get("version"))) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "requestId 已被其他 Mod 下载请求使用");
        }
        return downloadResponse(id, version, requestId, manifest(id, version), false);
    }

    private Map<String,Object> downloadResponse(String id, String version, String requestId,
                                                String json, boolean counted) {
        Map<String, Object> response = new java.util.LinkedHashMap<>();
        response.put("manifest", json);
        response.put("requestId", requestId);
        response.put("counted", counted);
        Map<String, String> signature = publisherSignature(id, version);
        if (!signature.isEmpty()) {
            response.put("publisherKeyId", signature.get("keyId"));
            response.put("publisherSignature", signature.get("signature"));
        }
        return response;
    }

    @Transactional
    public Map<String,Object> changeVisibility(String id,boolean enabled) {
        checkId(id);
        // Use the same lock order as saveManifest. Enabling a package requires
        // an actual public version, even during a concurrent first submission.
        if (jdbc.queryForList("SELECT mod_id FROM mod_packages WHERE mod_id=? FOR UPDATE", id).isEmpty()) {
            throw new ResponseStatusException(HttpStatus.NOT_FOUND, "Mod 不存在");
        }
        if (enabled && jdbc.queryForList(
                "SELECT id FROM mod_versions WHERE mod_id=? LIMIT 1 FOR UPDATE", id).isEmpty()) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "请先审核并发布草稿");
        }
        jdbc.update("UPDATE mod_packages SET enabled=?, authorization_revision=authorization_revision+1, updated_at=CURRENT_TIMESTAMP WHERE mod_id=?",enabled,id);
        return Map.of("id",id,"enabled",enabled);
    }
}
