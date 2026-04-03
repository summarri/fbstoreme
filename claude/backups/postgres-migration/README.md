# Postgres Migration — Pre-Change Backups

These are exact copies of files **before** the BoltDB → PostgreSQL migration changes.
Use these to revert any file if the migration causes issues.

## Files in This Backup

| Backup File | Original Location | Why It Was Changed |
|---|---|---|
| `bolt.go` | `backend/database/storage/bolt/bolt.go` | Added `Store` interface accessor methods + updated `access.NewStorage` call to use `DBBackend` |
| `storage.go` | `backend/database/storage/storage.go` | Changed return type from `*bolt.BoltStore` to `database.Store`; added postgres init path |
| `httpRouter.go` | `backend/http/httpRouter.go` | Changed `var store *bolt.BoltStore` to anonymous struct; `StartHttp` now accepts `database.Store` |
| `root.go` | `backend/cmd/root.go` | Changed `var store *bolt.BoltStore` to `database.Store`; updated field accessors |
| `structs.go` | `backend/common/settings/structs.go` | Added `DatabaseType` and `PostgresUrl` fields to `Server` struct |
| `access.go` | `backend/database/access/access.go` | Replaced `*storm.DB` field with `DBBackend` interface; removed storm import from this file |
| `go.mod` | `backend/go.mod` | Added `github.com/jackc/pgx/v5` and `github.com/golang-migrate/migrate/v4` dependencies |
| `config.yaml` | `backend/config.yaml` | Added `databaseType: "bolt"` default and `postgresUrl: ""` fields |
| `docker-compose.yaml` | `_docker/docker-compose.yaml` | Added `postgres` service for local development |

## How to Restore a File

Copy the backup file back to its original location. Example:

```bash
# Restore bolt.go
cp claude/backups/postgres-migration/bolt.go backend/database/storage/bolt/bolt.go

# Restore httpRouter.go
cp claude/backups/postgres-migration/httpRouter.go backend/http/httpRouter.go

# Restore all at once (run from repo root)
cp claude/backups/postgres-migration/bolt.go       backend/database/storage/bolt/bolt.go
cp claude/backups/postgres-migration/storage.go    backend/database/storage/storage.go
cp claude/backups/postgres-migration/httpRouter.go backend/http/httpRouter.go
cp claude/backups/postgres-migration/root.go       backend/cmd/root.go
cp claude/backups/postgres-migration/structs.go    backend/common/settings/structs.go
cp claude/backups/postgres-migration/access.go     backend/database/access/access.go
cp claude/backups/postgres-migration/go.mod        backend/go.mod
cp claude/backups/postgres-migration/config.yaml   backend/config.yaml
cp claude/backups/postgres-migration/docker-compose.yaml _docker/docker-compose.yaml
```
