-- FileBrowser Quantum — PostgreSQL Initial Schema
-- Replaces BoltDB (storm/v3) with PostgreSQL
-- SQLite (file index) is NOT migrated — it stays on EFS PVC unchanged

-- Users table
-- Nested structs (NonAdminEditable, Permissions, Sorting, Preview, etc.)
-- are stored as JSONB to match BoltDB/Storm serialization and avoid 30+ columns.
CREATE TABLE IF NOT EXISTS users (
    id                SERIAL PRIMARY KEY,
    username          TEXT UNIQUE NOT NULL,
    password          TEXT NOT NULL DEFAULT '',
    login_method      TEXT NOT NULL DEFAULT 'password',
    lock_password     BOOLEAN NOT NULL DEFAULT false,
    otp_enabled       BOOLEAN NOT NULL DEFAULT false,
    totp_secret       TEXT NOT NULL DEFAULT '',
    totp_nonce        TEXT NOT NULL DEFAULT '',
    show_first_login  BOOLEAN NOT NULL DEFAULT false,
    version           INT NOT NULL DEFAULT 0,
    permissions       JSONB NOT NULL DEFAULT '{}',
    scopes            JSONB NOT NULL DEFAULT '[]',
    tokens            JSONB NOT NULL DEFAULT '{}',
    settings          JSONB NOT NULL DEFAULT '{}'
    -- settings JSONB contains all NonAdminEditable fields serialized as JSON
);

CREATE INDEX IF NOT EXISTS idx_users_username ON users(username);

-- Share links table
-- CommonShare fields serialized as JSONB to match BoltDB struct serialization
CREATE TABLE IF NOT EXISTS shares (
    hash              TEXT PRIMARY KEY,
    user_id           INTEGER REFERENCES users(id) ON DELETE CASCADE,
    source            TEXT NOT NULL DEFAULT '',
    path              TEXT NOT NULL DEFAULT '',
    expire            BIGINT NOT NULL DEFAULT 0,
    password_hash     TEXT NOT NULL DEFAULT '',
    token             TEXT NOT NULL DEFAULT '',
    downloads         INT NOT NULL DEFAULT 0,
    version           INT NOT NULL DEFAULT 0,
    user_downloads    JSONB NOT NULL DEFAULT '{}',
    common            JSONB NOT NULL DEFAULT '{}'
    -- common JSONB contains all CommonShare fields serialized as JSON
);

CREATE INDEX IF NOT EXISTS idx_shares_user_id ON shares(user_id);
CREATE INDEX IF NOT EXISTS idx_shares_source_path ON shares(source, path);

-- Key-value config table (replaces BoltDB "config" bucket)
-- Stores: settings, server, auth_password, auth_proxy, auth_noauth, version
CREATE TABLE IF NOT EXISTS config (
    key   TEXT PRIMARY KEY,
    value JSONB NOT NULL DEFAULT '{}'
);

-- Access rules table (replaces BoltDB "access_rules" bucket)
-- Entire access state stored as a single JSON blob per key, matching current behavior.
-- Key is always "rules" — one row holds AllRules, Groups, RevokedTokens, HashedTokens.
CREATE TABLE IF NOT EXISTS access_rules (
    key   TEXT PRIMARY KEY,
    value JSONB NOT NULL DEFAULT '{}'
);

-- Index metadata table (replaces BoltDB IndexInfo storage)
-- Scanners map serialized as JSONB
CREATE TABLE IF NOT EXISTS index_metadata (
    source      TEXT NOT NULL,
    path        TEXT NOT NULL,
    complexity  BIGINT NOT NULL DEFAULT 0,
    num_dirs    BIGINT NOT NULL DEFAULT 0,
    num_files   BIGINT NOT NULL DEFAULT 0,
    scanners    JSONB NOT NULL DEFAULT '{}',
    PRIMARY KEY (source, path)
);

CREATE INDEX IF NOT EXISTS idx_index_metadata_source ON index_metadata(source);
