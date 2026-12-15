-- Fixed-window limits for public OPAQUE registration/login starts.
-- Only SHA-256 rate keys are stored; raw email addresses and client IPs are not persisted.
CREATE TABLE opaque_auth_rate_limit (
  rate_key CHAR(64) NOT NULL,
  bucket_start BIGINT NOT NULL,
  hits INT NOT NULL DEFAULT 0,
  PRIMARY KEY (rate_key, bucket_start),
  KEY idx_opaque_auth_rate_bucket (bucket_start)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
