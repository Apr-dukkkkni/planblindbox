package com.planblindbox.mod.service;

import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;
import java.util.Map;
import java.util.UUID;

/** Account-bound Publisher identity and owner-only MOD catalog queries. */
@Service
public class PublisherService {
    private final JdbcTemplate jdbc;

    public PublisherService(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Transactional
    public Map<String, Object> create(long ownerUserId, String requestedDisplayName) {
        if (requestedDisplayName == null) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Publisher 名称不能为空");
        }
        String displayName = requestedDisplayName.trim();
        if (displayName.length() < 2 || displayName.length() > 60) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Publisher 名称长度必须为 2 到 60 个字符");
        }
        if (!ownedPublisher(ownerUserId).isEmpty()) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "当前账号已经创建 Publisher");
        }

        // Use a server-generated namespace to prevent users from impersonating or
        // squatting on another Publisher's reverse-domain identifier.
        String publisherId = "com.planblindbox.user.u" + UUID.randomUUID().toString().replace("-", "");
        try {
            jdbc.update("""
                    INSERT INTO mod_publishers(publisher_id, owner_user_id, display_name, status)
                    VALUES (?, ?, ?, 'ACTIVE')
                    """, publisherId, ownerUserId, displayName);
        } catch (DuplicateKeyException duplicate) {
            // Covers the race where two create requests for the same account arrive together.
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Publisher 已存在，请刷新后重试");
        }
        return Map.of("registered", true, "publisherId", publisherId,
                "displayName", displayName, "status", "ACTIVE");
    }

    public Map<String, Object> mine(long ownerUserId) {
        List<Map<String, Object>> rows = ownedPublisher(ownerUserId);
        if (rows.isEmpty()) return Map.of("registered", false);
        Map<String, Object> result = new java.util.LinkedHashMap<>(rows.get(0));
        result.put("registered", true);
        return result;
    }

    public String requireOwnedPublisherId(long ownerUserId) {
        List<String> rows = jdbc.query("""
                SELECT publisher_id FROM mod_publishers
                WHERE owner_user_id=? AND status='ACTIVE'
                """, (rs, row) -> rs.getString(1), ownerUserId);
        if (rows.isEmpty()) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "请先创建 Publisher");
        }
        return rows.get(0);
    }

    public List<Map<String, Object>> listOwnedMods(long ownerUserId) {
        return jdbc.query("""
                SELECT m.mod_id, m.name, m.description, m.latest_version, m.enabled,
                       m.created_at, m.updated_at, d.version AS draft_version,
                       (SELECT COUNT(*) FROM mod_download_events e WHERE e.mod_id=m.mod_id) AS downloads
                FROM mod_packages m
                LEFT JOIN mod_drafts d ON d.mod_id=m.mod_id
                JOIN mod_publishers p ON p.publisher_id=m.publisher_id
                WHERE p.owner_user_id=? AND p.status='ACTIVE'
                ORDER BY m.updated_at DESC, m.mod_id ASC
                """, (rs, row) -> {
            Map<String, Object> item = new java.util.LinkedHashMap<>();
            item.put("id", rs.getString("mod_id"));
            item.put("name", rs.getString("name"));
            item.put("description", rs.getString("description"));
            item.put("latestVersion", rs.getString("latest_version"));
            item.put("draftVersion", rs.getString("draft_version"));
            item.put("enabled", rs.getBoolean("enabled"));
            item.put("createdAt", rs.getTimestamp("created_at"));
            item.put("updatedAt", rs.getTimestamp("updated_at"));
            item.put("downloads", rs.getLong("downloads"));
            return item;
        }, ownerUserId);
    }

    private List<Map<String, Object>> ownedPublisher(long ownerUserId) {
        return jdbc.query("""
                SELECT publisher_id, display_name, status, created_at, updated_at
                FROM mod_publishers WHERE owner_user_id=?
                """, (rs, row) -> {
            Map<String, Object> publisher = new java.util.LinkedHashMap<>();
            publisher.put("publisherId", rs.getString("publisher_id"));
            publisher.put("displayName", rs.getString("display_name"));
            publisher.put("status", rs.getString("status"));
            publisher.put("createdAt", rs.getTimestamp("created_at"));
            publisher.put("updatedAt", rs.getTimestamp("updated_at"));
            return publisher;
        }, ownerUserId);
    }
}
