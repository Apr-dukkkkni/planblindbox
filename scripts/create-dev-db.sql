-- MySQL 8.4, one-time local development setup.
-- Run as a database administrator on the same machine as the app.
-- The client prints the generated password once. Keep it for MOD_DB_PASSWORD.
-- Use new names if these are already taken. This script never drops a database.
CREATE DATABASE plan_mod_market_v18 CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE USER 'pbb_local_v18'@'localhost' IDENTIFIED BY RANDOM PASSWORD;
GRANT ALL PRIVILEGES ON `plan\_mod\_market\_v18`.* TO 'pbb_local_v18'@'localhost';
