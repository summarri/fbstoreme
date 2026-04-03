# BoltDB → PostgreSQL Migration Plan
## FileBrowser Quantum — Step-by-Step Implementation Guide

---

## Overview

| Item | Detail |
|---|---|
| **Goal** | Replace BoltDB (storm/v3) with PostgreSQL (AWS RDS), keep SQLite on EFS PVC |
| **Scope** | Backend only — no frontend changes |
| **Run locally** | Docker Compose with local PostgreSQL container |
| **Deploy** | EKS with AWS RDS PostgreSQL |
| **Estimated effort** | 3–4 weeks (solo) |
| **Risk** | Medium — interfaces exist but are BoltDB-specific, requires new abstraction layer |

---

## Critical Things to Understand Before Starting

### 1. The Store is Hardcoded to BoltDB

Every HTTP handler, every CLI command, and the HTTP router all reference `*bolt.BoltStore` directly:

```go
// http/httpRouter.go:37
var store *bolt.BoltStore
```

This is the single biggest structural change. You must introduce a common `Store` interface that both `BoltStore` and the new `PostgresStore` implement, then change all references from `*bolt.BoltStore` to that interface.

### 2. Three Layers of Persistence

The app has three distinct persistence patterns you must replicate:

| Layer | Current | What PostgreSQL replaces |
|---|---|---|
| Direct entity storage | Storm ORM | `pgx` / `database/sql` queries |
| In-memory cache (shares, access, index) | Go maps with RWMutex | **Keep as-is** — caches live in memory, PostgreSQL is just the source on startup/flush |
| JSON blob storage (settings, access rules) | Storm bucket key-value | PostgreSQL JSONB columns |

### 3. Access Rules are Stored as a Single JSON Blob

The entire `access.Storage` (AllRules, Groups, RevokedTokens, HashedTokens) is serialized as **one JSON object** and saved to the `access_rules` bucket. This maps cleanly to a single JSONB row in PostgreSQL.

### 4. Settings and Auth Config are Also JSON Blobs

`settings`, `server`, `auther`, and `version` are all stored as key-value pairs in the `config` bucket. These map to a simple `config(key TEXT, value JSONB)` table.

### 5. SQLite Does Not Change

The file index (`database/sql/`) is untouched. It runs as a separate persistent SQLite file (`index_all.db`) stored on EFS PVC. Zero code changes needed there.

---

## Architecture After Migration

```
┌────────────────────────────────────────────────────────────┐
│                   filebrowser Pod (EKS)                    │
│                                                            │
│  ┌──────────────────────────────────────────────────────┐  │
│  │  HTTP Handlers / CLI                                 │  │
│  │    store.Users.Get()  store.Share.Save()  etc.       │  │
│  └──────────────────────┬───────────────────────────────┘  │
│                         │                                  │
│  ┌──────────────────────▼───────────────────────────────┐  │
│  │  Store Interface (NEW)                               │  │
│  │   GetUsersStorage() / GetShareStorage() / etc.       │  │
│  └──────────────────────┬───────────────────────────────┘  │
│                         │                                  │
│  ┌──────────────────────▼───────────────────────────────┐  │
│  │  PostgresStore (NEW)  or  BoltStore (existing)       │  │
│  │  Selected by config: server.database.type            │  │
│  └──────────────────────┬───────────────────────────────┘  │
│                         │                                  │
│  ┌──────────────────────▼───────────────────────────────┐  │
│  │  In-Memory Caches (unchanged)                        │  │
│  │  Share: shareByHash, shareByPath                     │  │
│  │  Access: AllRules, Groups, Tokens (maps + RWMutex)   │  │
│  │  Indexing: indexCache                                │  │
│  └──────────────────────┬───────────────────────────────┘  │
│                         │                                  │
│  ┌───────────────────┐  │  ┌───────────────────────────┐  │
│  │ SQLite (EFS PVC)  │  │  │  PostgreSQL (AWS RDS)     │  │
│  │ index_all.db      │  └──►  users, shares, config,   │  │
│  │ (file index cache)│     │  access_rules, index_meta │  │
│  │ UNCHANGED         │     └───────────────────────────┘  │
│  └───────────────────┘                                     │
└────────────────────────────────────────────────────────────┘
```

---

## Step 1: Set Up Local PostgreSQL for Development

### 1.1 Add PostgreSQL to docker-compose

Edit `_docker/docker-compose.yaml` to add a local PostgreSQL service for development:

```yaml
services:
  postgres:
    image: postgres:16-alpine
    container_name: filebrowser-postgres
    environment:
      POSTGRES_USER: filebrowser
      POSTGRES_PASSWORD: filebrowser
      POSTGRES_DB: filebrowser
    ports:
      - "5432:5432"
    volumes:
      - postgres_data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U filebrowser"]
      interval: 5s
      timeout: 3s
      retries: 5

volumes:
  postgres_data:
```

### 1.2 Add PostgreSQL connection config to backend/config.yaml

Add a new `database` section to `backend/config.yaml`:

```yaml
server:
  port: 8080
  database: "./filebrowser.db"        # BoltDB path (still used if type=bolt)
  databaseType: "bolt"                # "bolt" or "postgres"
  postgresUrl: ""                     # Set for postgres: "postgres://user:pass@host:5432/db"
```

### 1.3 For local dev (without Docker Compose)

Run PostgreSQL locally:
```bash
# macOS
brew install postgresql@16 && brew services start postgresql@16

# Windows (Git Bash) — use Docker directly
docker run -d --name fb-postgres -p 5432:5432 \
  -e POSTGRES_USER=filebrowser \
  -e POSTGRES_PASSWORD=filebrowser \
  -e POSTGRES_DB=filebrowser \
  postgres:16-alpine
```

Local connection string:
```
postgres://filebrowser:filebrowser@localhost:5432/filebrowser?sslmode=disable
```

---

## Step 2: Add PostgreSQL Driver to go.mod

```bash
cd backend
go get github.com/jackc/pgx/v5
go get github.com/jackc/pgx/v5/pgxpool
go get github.com/golang-migrate/migrate/v4
go get github.com/golang-migrate/migrate/v4/database/postgres
go get github.com/golang-migrate/migrate/v4/source/file
go mod tidy
```

**Why `pgx` over `database/sql`:**
- Native PostgreSQL driver, best performance
- Built-in connection pooling (`pgxpool`)
- JSONB support without extra marshaling overhead
- `pgxpool.Pool` is safe for concurrent use (needed — the app has many goroutines)

---

## Step 3: Create Database Schema and Migrations

### 3.1 Create migrations directory

```
backend/database/migrations/
  001_initial_schema.up.sql
  001_initial_schema.down.sql
```

### 3.2 `001_initial_schema.up.sql`

```sql
-- Users table
-- All nested structs (NonAdminEditable, Permissions, Preview, Sorting, etc.)
-- are stored as JSONB to avoid an explosion of columns and to match
-- how BoltDB/Storm stores them (serialized structs).
CREATE TABLE users (
    id              SERIAL PRIMARY KEY,
    username        TEXT UNIQUE NOT NULL,
    password        TEXT NOT NULL,
    login_method    TEXT NOT NULL DEFAULT 'password',
    lock_password   BOOLEAN NOT NULL DEFAULT false,
    otp_enabled     BOOLEAN NOT NULL DEFAULT false,
    totp_secret     TEXT NOT NULL DEFAULT '',
    totp_nonce      TEXT NOT NULL DEFAULT '',
    show_first_login BOOLEAN NOT NULL DEFAULT false,
    version         INT NOT NULL DEFAULT 0,
    permissions     JSONB NOT NULL DEFAULT '{}',
    scopes          JSONB NOT NULL DEFAULT '[]',
    tokens          JSONB NOT NULL DEFAULT '{}',
    settings        JSONB NOT NULL DEFAULT '{}'
    -- settings JSONB holds all NonAdminEditable fields as a flat JSON object
    -- This avoids ~30 individual columns and mirrors the Storm struct serialization
);

CREATE INDEX idx_users_username ON users(username);

-- Share links
CREATE TABLE shares (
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
    -- common JSONB holds all CommonShare fields
);

CREATE INDEX idx_shares_user_id ON shares(user_id);
CREATE INDEX idx_shares_source_path ON shares(source, path);

-- Key-value config (replaces BoltDB "config" bucket)
-- Stores: settings, server, auther, version
CREATE TABLE config (
    key     TEXT PRIMARY KEY,
    value   JSONB NOT NULL
);

-- Access rules (replaces BoltDB "access_rules" bucket)
-- Entire access state stored as single JSON blob (matches current behavior)
CREATE TABLE access_rules (
    key     TEXT PRIMARY KEY,
    value   JSONB NOT NULL
);

-- Index metadata (replaces BoltDB IndexInfo storage)
CREATE TABLE index_metadata (
    path        TEXT NOT NULL,
    source      TEXT NOT NULL,
    complexity  BIGINT NOT NULL DEFAULT 0,
    num_dirs    BIGINT NOT NULL DEFAULT 0,
    num_files   BIGINT NOT NULL DEFAULT 0,
    scanners    JSONB NOT NULL DEFAULT '{}',
    PRIMARY KEY (source, path)
);

CREATE INDEX idx_index_metadata_source ON index_metadata(source);
```

### 3.3 `001_initial_schema.down.sql`

```sql
DROP TABLE IF EXISTS index_metadata;
DROP TABLE IF EXISTS access_rules;
DROP TABLE IF EXISTS config;
DROP TABLE IF EXISTS shares;
DROP TABLE IF EXISTS users;
```

---

## Step 4: Create the PostgreSQL Storage Backend

### 4.1 New directory structure

```
backend/database/storage/
    bolt/           ← untouched
    postgres/       ← NEW
        postgres.go         Pool init + PostgresStore struct
        migrations.go       Run migrations on startup
        users.go            Users StorageBackend impl
        share.go            Share StorageBackend impl
        auth.go             Auth StorageBackend impl
        config.go           Settings StorageBackend impl
        access.go           Access rules persistence
        indexing.go         Index metadata StorageBackend impl
    storage.go      ← MODIFIED: add postgres init path + Store interface
```

### 4.2 `postgres/postgres.go` — Pool and Store

```go
package postgres

import (
    "context"
    "github.com/jackc/pgx/v5/pgxpool"
    "github.com/gtsteffaniak/filebrowser/backend/auth"
    "github.com/gtsteffaniak/filebrowser/backend/common/settings"
    "github.com/gtsteffaniak/filebrowser/backend/database/access"
    "github.com/gtsteffaniak/filebrowser/backend/database/dbindex"
    "github.com/gtsteffaniak/filebrowser/backend/database/share"
    "github.com/gtsteffaniak/filebrowser/backend/database/users"
)

type PostgresStore struct {
    Users    *users.Storage
    Share    *share.Storage
    Auth     *auth.Storage
    Settings *settings.Storage
    Access   *access.Storage    // NOTE: Access embeds DB ref for Flush/Load
    Indexing *dbindex.Storage
    pool     *pgxpool.Pool
}

func NewStorage(ctx context.Context, connString string) (*PostgresStore, error) {
    pool, err := pgxpool.New(ctx, connString)
    if err != nil {
        return nil, err
    }
    if err := pool.Ping(ctx); err != nil {
        return nil, err
    }

    usersBack := &usersBackend{pool: pool}
    userStore := users.NewStorage(usersBack)

    authBack := &authBackend{pool: pool}
    authStore, err := auth.NewStorage(authBack, userStore)
    if err != nil {
        return nil, err
    }

    return &PostgresStore{
        Users:    userStore,
        Share:    share.NewStorage(&shareBackend{pool: pool}, userStore),
        Auth:     authStore,
        Settings: settings.NewStorage(&settingsBackend{pool: pool}),
        Access:   access.NewStorage(pool, userStore),  // needs pool ref for Flush/Load
        Indexing: dbindex.NewStorage(&indexingBackend{pool: pool}),
        pool:     pool,
    }, nil
}
```

### 4.3 `postgres/users.go` — Users StorageBackend

This implements `users.StorageBackend`. Key implementation notes:

```go
type usersBackend struct {
    pool *pgxpool.Pool
}

// GetBy handles both uint (ID lookup) and string (username lookup)
func (b *usersBackend) GetBy(i interface{}) (*users.User, error) {
    var row pgx.Row
    switch v := i.(type) {
    case uint:
        row = b.pool.QueryRow(ctx,
            `SELECT id, username, password, login_method, lock_password,
                    otp_enabled, totp_secret, totp_nonce, show_first_login,
                    version, permissions, scopes, tokens, settings
             FROM users WHERE id = $1`, v)
    case string:
        row = b.pool.QueryRow(ctx,
            `SELECT id, username, password, login_method, lock_password,
                    otp_enabled, totp_secret, totp_nonce, show_first_login,
                    version, permissions, scopes, tokens, settings
             FROM users WHERE username = $1`, v)
    }
    return scanUser(row)
}

// Save — upsert pattern (INSERT ... ON CONFLICT DO UPDATE)
func (b *usersBackend) Save(u *users.User, changePass bool, disableScopeChange bool) error {
    permJSON, _ := json.Marshal(u.Permissions)
    scopesJSON, _ := json.Marshal(u.Scopes)
    tokensJSON, _ := json.Marshal(u.Tokens)
    settingsJSON, _ := marshalUserSettings(u)  // marshal NonAdminEditable fields

    _, err := b.pool.Exec(ctx, `
        INSERT INTO users (username, password, login_method, lock_password,
                           otp_enabled, totp_secret, totp_nonce, show_first_login,
                           version, permissions, scopes, tokens, settings)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
        ON CONFLICT (username) DO UPDATE SET
            password = EXCLUDED.password,
            login_method = EXCLUDED.login_method,
            ...
    `, u.Username, u.Password, ...)
    return err
}

// Update — selective field update via reflection (same logic as BoltDB impl)
func (b *usersBackend) Update(u *users.User, adminActor bool, fields ...string) error {
    // Build dynamic SET clause from fields list
    // For JSON fields (permissions, scopes, tokens, settings), re-serialize entire JSONB
}

// Gets — return all users
func (b *usersBackend) Gets() ([]*users.User, error) {
    rows, _ := b.pool.Query(ctx, `SELECT ... FROM users ORDER BY id`)
    // scan each row
}
```

**Important**: The `Update()` method in BoltDB uses reflection (`db.UpdateField`) to update individual struct fields. In PostgreSQL, build a dynamic `SET col=$N` clause based on the `fields` slice. JSON fields (permissions, scopes, tokens, settings) must be re-serialized as complete JSONB even on partial updates.

### 4.4 `postgres/share.go` — Share StorageBackend

```go
type shareBackend struct {
    pool *pgxpool.Pool
}

func (b *shareBackend) All() ([]*share.Link, error) {
    rows, _ := b.pool.Query(ctx, `SELECT hash, user_id, source, path, expire,
        password_hash, token, downloads, version, user_downloads, common FROM shares`)
    // scan + unmarshal common JSONB into CommonShare
}

func (b *shareBackend) GetByHash(hash string) (*share.Link, error) {
    row := b.pool.QueryRow(ctx, `SELECT ... FROM shares WHERE hash = $1`, hash)
    return scanLink(row)
}

func (b *shareBackend) Gets(path, source string, id uint) ([]*share.Link, error) {
    rows, _ := b.pool.Query(ctx,
        `SELECT ... FROM shares WHERE source=$1 AND path=$2 AND user_id=$3`,
        source, path, id)
}

func (b *shareBackend) Save(s *share.Link) error {
    commonJSON, _ := json.Marshal(s.CommonShare)
    downloadsJSON, _ := json.Marshal(s.UserDownloads)
    _, err := b.pool.Exec(ctx, `
        INSERT INTO shares (hash, user_id, source, path, expire, password_hash,
                            token, downloads, version, user_downloads, common)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
        ON CONFLICT (hash) DO UPDATE SET ...
    `, s.Hash, s.UserID, ...)
    return err
}
```

**Note on `sync.Mutex` on Link**: The `Link` struct has a `Mu sync.Mutex` field. This is an in-memory lock for concurrent access — it doesn't serialize to/from the database. Skip it during scan/marshal.

### 4.5 `postgres/config.go` — Settings StorageBackend

```go
type settingsBackend struct {
    pool *pgxpool.Pool
}

func (b *settingsBackend) Get() (*settings.Settings, error) {
    var value []byte
    err := b.pool.QueryRow(ctx, `SELECT value FROM config WHERE key='settings'`).Scan(&value)
    var s settings.Settings
    json.Unmarshal(value, &s)
    return &s, err
}

func (b *settingsBackend) Save(s *settings.Settings) error {
    data, _ := json.Marshal(s)
    _, err := b.pool.Exec(ctx,
        `INSERT INTO config (key, value) VALUES ('settings', $1)
         ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value`, data)
    return err
}

// Same pattern for GetServer/SaveServer using key='server'
```

### 4.6 `postgres/access.go` — Access Rules Persistence

Access uses `storm.DB` directly (not via a backend interface). You need to adapt `access.Storage` to optionally use a PostgreSQL connection instead. The cleanest approach without rewriting `access.go`:

Create a thin interface:

```go
// In database/access/db_backend.go (NEW)
type DBBackend interface {
    SaveAccessRules(data []byte) error
    LoadAccessRules() ([]byte, error)
}
```

Then in `access.Storage`, replace the `DB *storm.DB` field with `DBBackend`.

PostgreSQL implementation:
```go
type postgresAccessBackend struct {
    pool *pgxpool.Pool
}

func (b *postgresAccessBackend) SaveAccessRules(data []byte) error {
    _, err := b.pool.Exec(ctx,
        `INSERT INTO access_rules (key, value) VALUES ('rules', $1)
         ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value`, data)
    return err
}

func (b *postgresAccessBackend) LoadAccessRules() ([]byte, error) {
    var data []byte
    err := b.pool.QueryRow(ctx,
        `SELECT value FROM access_rules WHERE key='rules'`).Scan(&data)
    return data, err
}
```

### 4.7 `postgres/indexing.go` — Index Metadata StorageBackend

```go
type indexingBackend struct {
    pool *pgxpool.Pool
}

func (b *indexingBackend) All() ([]*dbindex.IndexInfo, error) {
    rows, _ := b.pool.Query(ctx,
        `SELECT path, source, complexity, num_dirs, num_files, scanners FROM index_metadata`)
    // scan rows, unmarshal scanners JSONB into map[string]*PersistedScannerInfo
}

func (b *indexingBackend) GetBySource(source string) ([]*dbindex.IndexInfo, error) {
    rows, _ := b.pool.Query(ctx,
        `SELECT ... FROM index_metadata WHERE source = $1`, source)
}

func (b *indexingBackend) Save(info *dbindex.IndexInfo) error {
    scannersJSON, _ := json.Marshal(info.Scanners)
    _, err := b.pool.Exec(ctx, `
        INSERT INTO index_metadata (source, path, complexity, num_dirs, num_files, scanners)
        VALUES ($1,$2,$3,$4,$5,$6)
        ON CONFLICT (source, path) DO UPDATE SET
            complexity = EXCLUDED.complexity,
            num_dirs = EXCLUDED.num_dirs,
            num_files = EXCLUDED.num_files,
            scanners = EXCLUDED.scanners
    `, info.Source, info.Path, info.Complexity, info.NumDirs, info.NumFiles, scannersJSON)
    return err
}
```

---

## Step 5: Introduce the Store Interface

This is the structural change that makes everything else work.

### 5.1 Create `database/store.go` (NEW file)

```go
package database

import (
    "github.com/gtsteffaniak/filebrowser/backend/auth"
    "github.com/gtsteffaniak/filebrowser/backend/common/settings"
    "github.com/gtsteffaniak/filebrowser/backend/database/access"
    "github.com/gtsteffaniak/filebrowser/backend/database/dbindex"
    "github.com/gtsteffaniak/filebrowser/backend/database/share"
    "github.com/gtsteffaniak/filebrowser/backend/database/users"
)

// Store is the application-level database interface.
// Both BoltStore and PostgresStore implement this.
type Store interface {
    GetUsers() *users.Storage
    GetShare() *share.Storage
    GetAuth() *auth.Storage
    GetSettings() *settings.Storage
    GetAccess() *access.Storage
    GetIndexing() *dbindex.Storage
}
```

### 5.2 Make BoltStore implement Store

Add accessor methods to `database/storage/bolt/bolt.go`:

```go
func (s *BoltStore) GetUsers() *users.Storage    { return s.Users }
func (s *BoltStore) GetShare() *share.Storage    { return s.Share }
func (s *BoltStore) GetAuth() *auth.Storage      { return s.Auth }
func (s *BoltStore) GetSettings() *settings.Storage { return s.Settings }
func (s *BoltStore) GetAccess() *access.Storage  { return s.Access }
func (s *BoltStore) GetIndexing() *dbindex.Storage { return s.Indexing }
```

### 5.3 Make PostgresStore implement Store

Same accessor methods on `PostgresStore`.

### 5.4 Update `storage/storage.go` — config-driven selection

```go
func InitializeDb(config settings.Server) (database.Store, bool, error) {
    switch config.DatabaseType {
    case "postgres":
        store, err := postgres.NewStorage(context.Background(), config.PostgresUrl)
        // run migrations, load caches, quickSetup if new
        return store, isNew, err
    default: // "bolt"
        // existing bolt initialization
        return bolt.NewStorage(...)
    }
}
```

### 5.5 Update `http/httpRouter.go`

Change:
```go
// Before
var store *bolt.BoltStore

// After
import "github.com/gtsteffaniak/filebrowser/backend/database"
var store database.Store
```

Update all usages:
```go
// Before
store.Users.Get(id)
store.Share.Save(link)

// After
store.GetUsers().Get(id)
store.GetShare().Save(link)
```

This is a mechanical find-replace across all HTTP handler files. The method signatures don't change, only the accessor.

---

## Step 6: Run Migrations on Startup

### 6.1 `postgres/migrations.go`

```go
package postgres

import (
    "github.com/golang-migrate/migrate/v4"
    _ "github.com/golang-migrate/migrate/v4/database/postgres"
    _ "github.com/golang-migrate/migrate/v4/source/file"
)

func RunMigrations(connString string) error {
    m, err := migrate.New(
        "file://database/migrations",
        connString,
    )
    if err != nil {
        return err
    }
    if err := m.Up(); err != nil && err != migrate.ErrNoChange {
        return err
    }
    return nil
}
```

Called from `postgres.NewStorage()` before anything else.

---

## Step 7: Update Configuration

### 7.1 Add to `common/settings/structs.go` Server struct

```go
type Server struct {
    // ... existing fields ...
    DatabaseType string `yaml:"databaseType"` // "bolt" or "postgres"
    PostgresUrl  string `yaml:"postgresUrl"`  // connection string
}
```

### 7.2 Local dev `backend/test_config.yaml`

```yaml
server:
  port: 8080
  databaseType: "postgres"
  postgresUrl: "postgres://filebrowser:filebrowser@localhost:5432/filebrowser?sslmode=disable"
```

### 7.3 Keep `databaseType: "bolt"` as the default in `backend/config.yaml`

This ensures nothing breaks for existing users who don't configure PostgreSQL.

---

## Step 8: Graceful Shutdown — Keep Flush Calls

The shutdown sequence in `http/httpRouter.go` calls:
```go
store.Share.Flush()
store.Access.Flush()
store.Indexing.Flush()
```

These already go through the storage wrappers, not directly to BoltDB — so they work unchanged as long as the PostgreSQL backends correctly implement `Save()` in their `Flush()` calls.

No changes needed here.

---

## Step 9: Local End-to-End Test Checklist

Before moving to EKS, verify each feature locally:

```
[ ] App starts and connects to PostgreSQL
[ ] Migrations run automatically on first start
[ ] Admin user is created on fresh database (quickSetup)
[ ] Login works (password auth)
[ ] Create a new user — appears in postgres users table
[ ] Change user password
[ ] Browse files
[ ] File search works (SQLite index — should be unchanged)
[ ] Create a share link — appears in postgres shares table
[ ] Access share link via hash
[ ] Share expiry works
[ ] Access rules: deny a path for a user
[ ] Access rules persist after restart (Flush → Load roundtrip)
[ ] Settings change (e.g. dark mode) persists after restart
[ ] API tokens work (stored in users.tokens JSONB)
[ ] TOTP 2FA works
[ ] App restarts cleanly (migrations show ErrNoChange, not error)
[ ] App works with databaseType: "bolt" (regression — unchanged path)
```

---

## Step 10: EKS Deployment

### 10.1 AWS RDS Setup

```
Engine:          PostgreSQL 16
Instance class:  db.t4g.small (start small, scale up)
Storage:         20GB gp3 (auto-scale enabled)
Multi-AZ:        Yes (for production)
Backup:          7-day retention
Parameter group: max_connections=100 (match pgxpool MaxConns)
VPC:             Same VPC as EKS cluster
Security group:  Allow 5432 from EKS node security group only
```

### 10.2 EFS PVC for SQLite only

```yaml
# k8s/pvc-sqlite.yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: filebrowser-sqlite-pvc
spec:
  accessModes:
    - ReadWriteMany           # EFS supports this
  storageClassName: efs-sc
  resources:
    requests:
      storage: 5Gi            # SQLite index is small
```

### 10.3 Kubernetes Secret for PostgreSQL credentials

```bash
kubectl create secret generic filebrowser-db-secret \
  --from-literal=postgres-url="postgres://filebrowser:STRONGPASSWORD@rds-endpoint:5432/filebrowser?sslmode=require"
```

### 10.4 Deployment manifest

```yaml
# k8s/deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: filebrowser
spec:
  replicas: 2                 # Now safe — BoltDB file lock is gone
  template:
    spec:
      containers:
        - name: filebrowser
          image: your-ecr/filebrowser:latest
          env:
            - name: FILEBROWSER_DATABASE_TYPE
              value: "postgres"
            - name: FILEBROWSER_POSTGRES_URL
              valueFrom:
                secretKeyRef:
                  name: filebrowser-db-secret
                  key: postgres-url
          volumeMounts:
            - name: sqlite-data
              mountPath: /home/filebrowser/data   # SQLite index file lives here
            - name: browse-files
              mountPath: /srv
      volumes:
        - name: sqlite-data
          persistentVolumeClaim:
            claimName: filebrowser-sqlite-pvc
        - name: browse-files
          persistentVolumeClaim:
            claimName: filebrowser-files-pvc
```

### 10.5 Environment variable support

Add env var override support in `common/settings/` (if not already present):

```go
// Read FILEBROWSER_DATABASE_TYPE and FILEBROWSER_POSTGRES_URL env vars
// and override config file values
```

---

## Summary: Files to Create / Modify

### New files
| File | Purpose |
|---|---|
| `backend/database/store.go` | Store interface |
| `backend/database/storage/postgres/postgres.go` | PostgresStore + pool init |
| `backend/database/storage/postgres/migrations.go` | golang-migrate runner |
| `backend/database/storage/postgres/users.go` | Users backend |
| `backend/database/storage/postgres/share.go` | Share backend |
| `backend/database/storage/postgres/auth.go` | Auth backend |
| `backend/database/storage/postgres/config.go` | Settings backend |
| `backend/database/storage/postgres/access.go` | Access rules backend |
| `backend/database/storage/postgres/indexing.go` | Index metadata backend |
| `backend/database/access/db_backend.go` | DBBackend interface (decouples storm) |
| `backend/database/migrations/001_initial_schema.up.sql` | Schema |
| `backend/database/migrations/001_initial_schema.down.sql` | Rollback |

### Modified files
| File | Change |
|---|---|
| `backend/go.mod` | Add pgx/v5, golang-migrate |
| `backend/database/storage/bolt/bolt.go` | Add Store interface methods |
| `backend/database/storage/storage.go` | Add postgres init path, return Store interface |
| `backend/database/access/access.go` | Replace `*storm.DB` field with `DBBackend` interface |
| `backend/common/settings/structs.go` | Add DatabaseType, PostgresUrl fields |
| `backend/http/httpRouter.go` | Change `var store *bolt.BoltStore` to `database.Store` |
| `backend/cmd/root.go` | Update store variable type |
| `_docker/docker-compose.yaml` | Add postgres service |
| `backend/config.yaml` | Add databaseType default |

### Unchanged files (critical — do not touch)
| File | Reason |
|---|---|
| `backend/database/sql/` (all) | SQLite index — stays on EFS |
| `backend/database/users/storage.go` | Interface stays the same |
| `backend/database/share/storage.go` | Interface stays the same |
| `backend/database/dbindex/storage.go` | Interface stays the same |
| `backend/http/` handlers | Only store accessor changes (mechanical) |
| All frontend files | Zero frontend changes |

---

## Estimated Timeline

| Phase | Tasks | Duration |
|---|---|---|
| **Phase 1** | Step 1–3: Local Postgres + Schema + go.mod | 3 days |
| **Phase 2** | Step 4: Build all 6 PostgreSQL backends | 8 days |
| **Phase 3** | Step 5–6: Store interface + migrations | 2 days |
| **Phase 4** | Step 7–8: Config + shutdown wiring | 1 day |
| **Phase 5** | Step 9: Local E2E testing + bug fixes | 4 days |
| **Phase 6** | Step 10: EKS deployment | 2 days |
| **Buffer** | Edge cases, access rule testing, auth flows | 3 days |
| **Total** | | **~3.5 weeks** |
