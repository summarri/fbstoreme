# DynamoDB Migration Assessment

## TL;DR

Migrating to DynamoDB is a **large, high-risk effort** — roughly **2–3 months** of backend engineering work.
The BoltDB portion is manageable due to existing interface abstraction. The SQLite/IndexDB portion is the real problem — DynamoDB is fundamentally incompatible with how the file index works.

---

## What the App Currently Uses

| Database | Role | Data |
|---|---|---|
| **BoltDB** (storm/v3) | Primary persistent store | Users, shares, settings, auth config, access rules, index metadata |
| **SQLite** | File index + search | Millions of file records, full-text search, duplicate detection |

---

## Part 1: BoltDB → DynamoDB

### Complexity: MEDIUM

**Why it's feasible:**
The codebase already has a clean interface abstraction. Each entity has a `StorageBackend` interface:

```
database/crud/crud.go         → generic CrudBackend[T] interface
database/users/storage.go     → users.StorageBackend
database/share/storage.go     → share.StorageBackend
database/dbindex/storage.go   → dbindex.StorageBackend
database/access/access.go     → access.StorageBackend
database/storage/bolt/        → current concrete implementation
```

To migrate BoltDB, you create a new `database/storage/dynamodb/` package that implements the same interfaces. The rest of the codebase doesn't change.

**What must be built:**

| BoltDB Entity | DynamoDB Equivalent | Notes |
|---|---|---|
| Users | Table `users` | PK: `userId`, GSI on `username` for username lookup |
| Shares/Links | Table `shares` | PK: `hash`, GSI on `userId` + GSI on `source#path` |
| Settings & Auth Config | Table `config` | PK: `configKey` (settings, server, auther, version) |
| Access Rules | Table `access_rules` | PK: `ruleKey`, serialize JSON |
| Index Metadata | Table `index_metadata` | PK: `source#path` |

**Non-trivial DynamoDB design challenges:**

1. **Multi-field queries**: `share.Gets(path, source, userID)` queries by 3 fields simultaneously — needs composite GSIs, not straightforward
2. **Transactions**: BoltDB uses bucket-level transactions; DynamoDB transactions are limited to 100 items and cost more
3. **Atomic counters**: User ID auto-increment needs a DynamoDB atomic counter workaround
4. **Pagination**: BoltDB `GetAll()` returns everything; DynamoDB requires paginated scans on large tables
5. **Caching stays**: The in-memory caches (share hash/path cache, access rule cache) are in the storage wrapper layer — they stay as-is, only the backend changes

**Estimated effort: 3–4 weeks** (Go developer familiar with DynamoDB)

---

## Part 2: SQLite (IndexDB) → DynamoDB

### Complexity: VERY HIGH — borderline incompatible

This is the hard part. The SQLite IndexDB is a **file system metadata index** that stores potentially millions of records and runs complex queries. DynamoDB is not designed for this.

### The IndexDB schema (what needs to move):

```sql
CREATE TABLE index_items (
    source      TEXT,
    path        TEXT,       -- full file path
    parent_path TEXT,       -- parent dir (for directory listing)
    name        TEXT,
    size        INTEGER,
    mod_time    INTEGER,
    type        TEXT,       -- "file" or "directory"
    is_dir      BOOLEAN,
    is_hidden   BOOLEAN,
    has_preview BOOLEAN,
    last_updated INTEGER,
    PRIMARY KEY (source, path)
);
-- Indexes on: (source, parent_path), (source, size), (source, last_updated)
```

### Why DynamoDB is a poor fit:

| IndexDB Operation | DynamoDB Problem |
|---|---|
| `SELECT * WHERE source=X AND parent_path=Y` (directory listing) | Needs GSI — works but expensive at scale |
| `SELECT * WHERE source=X AND last_updated < cutoff` (stale cleanup) | Needs GSI on `last_updated` — table scan risk |
| `SELECT * WHERE source=X AND path LIKE '%searchterm%'` (file search) | **DynamoDB cannot do substring search — period** |
| `SELECT * ORDER BY size DESC LIMIT N` (largest files) | Full scan required — no ORDER BY in DynamoDB |
| Bulk insert 2500 items in a transaction | DynamoDB BatchWriteItem max is **25 items** per request — 100x more API calls |
| `GROUP BY size HAVING COUNT > 1` (duplicate detection) | **Impossible in DynamoDB** — requires application-side aggregation |
| Integrity check + auto-recreate on corruption | No equivalent in DynamoDB |

### What DynamoDB migration for IndexDB actually requires:

```
Option A: DynamoDB + OpenSearch
  DynamoDB ─── DynamoDB Streams ──► Lambda ──► OpenSearch
    │                                               │
    └── stores file metadata                       └── handles full-text search
                                                       and large file queries

  Cost: Very high. Adds Lambda, DynamoDB Streams, OpenSearch cluster.
  Complexity: Extremely high. Two new AWS services, stream processing, sync issues.
```

```
Option B: Keep SQLite for IndexDB, migrate only BoltDB
  DynamoDB ─── users, shares, settings, access rules
  SQLite   ─── file index (stays as-is, on EFS PVC)

  Cost: Low additional cost.
  Complexity: Medium. Only BoltDB migration needed.
  Tradeoff: Still need one EFS PVC for the SQLite index file.
```

```
Option C: Replace SQLite with DynamoDB + accept limitations
  - Remove full-text search (or implement naive scan)
  - Remove duplicate detection feature
  - Accept high DynamoDB read/write costs for large file indexes
  - Implement app-side pagination for all queries

  This is effectively a feature regression.
```

**Estimated effort for full SQLite replacement: 8–12 weeks**, requires additional AWS services, and results in higher operational cost.

---

## Full Migration Complexity Summary

| Component | Effort | Risk | AWS Services Needed |
|---|---|---|---|
| BoltDB → DynamoDB | 3–4 weeks | Medium | DynamoDB (1 table or multi-table) |
| SQLite IndexDB → DynamoDB | 8–12 weeks | Very High | DynamoDB + OpenSearch + Lambda + Streams |
| SQLite IndexDB → keep on EFS | 0 weeks | Low | EFS PVC (already needed) |
| **Total (full migration)** | **~3 months** | **High** | **DynamoDB, OpenSearch, Lambda, Streams** |
| **Total (BoltDB only)** | **~4 weeks** | **Medium** | **DynamoDB only** |

---

## Better Alternatives to Consider

### Option 1: Keep embedded DBs on EFS (simplest)
- BoltDB and SQLite stay as-is
- EFS PVC provides persistence across pod restarts
- No code changes required
- Limitation: single replica (no horizontal scaling of the app)
- **Best if**: You don't need to scale beyond 1–2 instances

### Option 2: Migrate BoltDB to DynamoDB only (recommended if cloud-native is required)
- Keep SQLite on EFS for the file index
- Migrate BoltDB (users, shares, settings) to DynamoDB
- Pods become mostly stateless — only the SQLite index file needs EFS
- The SQLite index can be rebuilt from the filesystem if lost (it's a cache, not source of truth)
- **Best if**: You want a managed database for user/share data but don't want full complexity

### Option 3: Migrate BoltDB to RDS PostgreSQL (better than DynamoDB for this use case)
- PostgreSQL supports the same query patterns as BoltDB natively
- Full-text search is built-in (no OpenSearch needed)
- `GROUP BY`, aggregations, `LIKE` queries all work
- SQLite IndexDB could also migrate to PostgreSQL with minimal query changes
- DynamoDB's NoSQL model is a poor fit for this relational data
- **Best if**: You want fully managed DB without the DynamoDB impedance mismatch

---

## Recommendation

**Do not do a full DynamoDB migration.** The SQLite file index is architecturally incompatible with DynamoDB without adding OpenSearch, which significantly increases cost and operational complexity.

**Recommended path for EKS:**

```
Short term:   EFS PVC for both BoltDB + SQLite (zero code changes)
Medium term:  Migrate BoltDB → DynamoDB, keep SQLite on EFS PVC
Long term:    If horizontal scaling is needed, evaluate PostgreSQL for both
```

The interface abstraction already in place makes the BoltDB → DynamoDB migration clean when the time comes. The SQLite index is a cache that can be rebuilt — so even if the EFS volume is lost, the data is not gone.
