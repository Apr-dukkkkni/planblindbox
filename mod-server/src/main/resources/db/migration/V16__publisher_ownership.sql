-- Publisher ownership: bind newly created publishers to an authenticated account.
-- Existing publisher IDs are reserved as LEGACY and deliberately remain unowned.
-- Collation policy: publisher_id columns use utf8mb4_0900_ai_ci to match the
-- existing mod_publisher_signing_key.publisher_id column and the new parent key.

CREATE TABLE mod_publishers (
  publisher_id VARCHAR(100) NOT NULL PRIMARY KEY,
  owner_user_id BIGINT NULL,
  display_name VARCHAR(60) NOT NULL,
  status VARCHAR(16) NOT NULL DEFAULT 'LEGACY',
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  CONSTRAINT uk_mod_publisher_owner UNIQUE (owner_user_id),
  CONSTRAINT fk_mod_publisher_owner FOREIGN KEY (owner_user_id)
    REFERENCES community_user(user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE INDEX idx_mod_publisher_status ON mod_publishers(status);

-- Reserve every Publisher namespace already represented by a signing key.
-- These records have no owner and cannot be claimed by ordinary users.
INSERT INTO mod_publishers (publisher_id, owner_user_id, display_name, status)
SELECT DISTINCT publisher_id, NULL, LEFT(publisher_id, 60), 'LEGACY'
FROM mod_publisher_signing_key;

-- Explicitly match the existing Publisher ID collation used by
-- mod_publishers.publisher_id and mod_publisher_signing_key.publisher_id.
ALTER TABLE mod_packages
  ADD COLUMN publisher_id VARCHAR(100)
    CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL
    AFTER description;

ALTER TABLE mod_versions
  ADD COLUMN publisher_id VARCHAR(100)
    CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL
    AFTER manifest_json;

-- Backfill only cryptographically signed historical versions. The two key
-- fingerprint columns have different MySQL collations, so compare their exact
-- UTF-8 bytes. CAST AS BINARY is supported by both MySQL and H2.
-- Use correlated subqueries instead of MySQL UPDATE ... JOIN so the same
-- migration also runs in the H2 MySQL-mode integration-test database.
UPDATE mod_versions
SET publisher_id = (
  SELECT k.publisher_id
  FROM mod_publisher_signing_key k
  WHERE CAST(k.key_id AS BINARY(64)) =
        CAST(mod_versions.publisher_key_id AS BINARY(64))
)
WHERE publisher_key_id IS NOT NULL
  AND publisher_signature IS NOT NULL
  AND EXISTS (
    SELECT 1
    FROM mod_publisher_signing_key k
    WHERE CAST(k.key_id AS BINARY(64)) =
          CAST(mod_versions.publisher_key_id AS BINARY(64))
  );

-- Bind a package only when every existing version has the same known Publisher.
-- Mixed/unsigned histories stay unowned to avoid accidentally transferring ownership.
UPDATE mod_packages
SET publisher_id = (
  SELECT MIN(v.publisher_id)
  FROM mod_versions v
  WHERE v.mod_id = mod_packages.mod_id
  GROUP BY v.mod_id
  HAVING COUNT(*) = COUNT(v.publisher_id)
     AND COUNT(DISTINCT v.publisher_id) = 1
)
WHERE EXISTS (
  SELECT 1
  FROM mod_versions v
  WHERE v.mod_id = mod_packages.mod_id
  GROUP BY v.mod_id
  HAVING COUNT(*) = COUNT(v.publisher_id)
     AND COUNT(DISTINCT v.publisher_id) = 1
);

CREATE INDEX idx_mod_packages_publisher ON mod_packages(publisher_id, updated_at);
CREATE INDEX idx_mod_versions_publisher ON mod_versions(publisher_id, mod_id);

ALTER TABLE mod_publisher_signing_key
  ADD CONSTRAINT fk_mod_signing_key_publisher
  FOREIGN KEY (publisher_id) REFERENCES mod_publishers(publisher_id);

ALTER TABLE mod_packages
  ADD CONSTRAINT fk_mod_package_publisher
  FOREIGN KEY (publisher_id) REFERENCES mod_publishers(publisher_id);

ALTER TABLE mod_versions
  ADD CONSTRAINT fk_mod_version_publisher
  FOREIGN KEY (publisher_id) REFERENCES mod_publishers(publisher_id);
