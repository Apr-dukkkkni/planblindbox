-- One pending submission per package. Public reads and capability checks use
-- mod_versions exclusively. Unreviewed bytes must never enter that table.
CREATE TABLE mod_drafts (
  mod_id VARCHAR(100) NOT NULL PRIMARY KEY,
  version VARCHAR(64) NOT NULL,
  manifest_json MEDIUMTEXT NOT NULL,
  publisher_key_id CHAR(64) NOT NULL,
  publisher_signature VARCHAR(128) NOT NULL,
  updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_mod_draft_package FOREIGN KEY (mod_id)
    REFERENCES mod_packages(mod_id) ON DELETE CASCADE
) ENGINE=InnoDB;
