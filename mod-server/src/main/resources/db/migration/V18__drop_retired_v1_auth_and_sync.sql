-- Both V1 endpoints already return HTTP 410. The active OPAQUE registration
-- record and wrapped AMK live in user_opaque_credential, never in these tables.
DROP TABLE IF EXISTS password_reset_challenge;
DROP TABLE IF EXISTS password_reset_budget;
DROP TABLE IF EXISTS password_reset_rate;
DROP TABLE IF EXISTS password_reset_cooldown;
DROP TABLE IF EXISTS user_sync_crypto_config;
ALTER TABLE community_user DROP COLUMN password_hash;
