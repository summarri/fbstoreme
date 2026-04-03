-- Rollback: drop all tables created in 001_initial_schema.up.sql
DROP TABLE IF EXISTS index_metadata;
DROP TABLE IF EXISTS access_rules;
DROP TABLE IF EXISTS config;
DROP TABLE IF EXISTS shares;
DROP TABLE IF EXISTS users;
