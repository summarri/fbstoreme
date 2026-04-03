# FileBrowser Quantum — Architecture & Workflow Q&A

---

## 1. What database does the application use?

The application uses **two embedded databases** — no external database server is required.

| Database | Library | Purpose |
|---|---|---|
| **BoltDB** (`.db` file) | `asdine/storm/v3` | Stores users, shares, settings, permissions |
| **SQLite** (in-memory + file) | `modernc.org/sqlite` | Full-text search index, file metadata, scan state |

**Key details:**
- Both databases are file-based and embedded in the binary — no PostgreSQL, MySQL, or Redis needed.
- Default path: `/home/filebrowser/data/database.db` (set via `FILEBROWSER_DATABASE` env var).
- SQLite index is rebuilt automatically on startup if it doesn't exist.
- **For cloud/EKS deployments**, the database file must be stored on a **persistent volume** (PVC), not inside the container — otherwise all users and settings are lost on pod restart.

---

## 2. What do `nginx-proxy-auth`, `nginx-proxy-jwt`, and `filebrowser-jwt-1` do?

These are **test infrastructure containers only** — they are not part of the production application. They exist solely to simulate real-world authentication scenarios for Playwright E2E tests.

### `filebrowser` (main app — proxy auth mode)
- Runs the actual FileBrowser application on port `8080`.
- Configured with `auth.methods.proxy.enabled: true` — it does **not** handle login itself.
- It trusts an incoming HTTP header `X-Username` as the authenticated user identity.
- Source path: `../frontend/tests/playwright-files`.

### `nginx-proxy-auth`
- An Nginx reverse proxy listening on **port 80**.
- Performs **HTTP Basic Auth** (username/password via `.htpasswd` file).
- On successful login, injects the `X-Username` header into the proxied request to FileBrowser.
- Simulates a corporate SSO/proxy auth pattern where the proxy handles authentication and FileBrowser only handles authorization.
- Flow: `Browser → nginx (authenticates) → injects X-Username header → filebrowser (trusts header)`

### `nginx-proxy-jwt` + `filebrowser-jwt-1`
- `filebrowser-jwt-1` runs FileBrowser configured with `auth.methods.jwt.enabled: true`.
- It expects a JWT token in the `X-JWT-Assertion` header and validates it using a shared secret.
- `nginx-proxy-jwt` simulates 4 different JWT scenarios on 4 ports:
  - **Port 8081** — Admin user JWT (valid token, admin group)
  - **Port 8082** — Regular user JWT (valid token, standard group)
  - **Port 8083** — Wrong secret JWT (tests that invalid signatures are rejected)
  - **Port 8084** — No JWT (tests that unauthenticated requests are blocked)
- This simulates enterprise SSO like AWS Cognito, Okta, or Azure AD injecting JWTs via a gateway.

### Why do they matter?
These containers prove that FileBrowser's **proxy auth** and **JWT auth** modes work correctly before any release. They are critical for CI/CD but **should not be deployed in production** as-is — the JWT secrets and `.htpasswd` credentials are test values only.

---

## 3. EKS Deployment — One Container = One Pod?

**Yes**, in Kubernetes (including EKS), the standard pattern is **one container = one Pod** (or one pod with a single primary container). The Docker Compose "parent folder" named `docker` in Docker Desktop is just a visual grouping of the compose project — it has no equivalent concept in Kubernetes.

### How it maps from Docker Compose to EKS

| Docker Compose Service | EKS Equivalent | Notes |
|---|---|---|
| `filebrowser` | `Deployment` + `ClusterIP Service` | Main application pod |
| `nginx-proxy-auth` | `Deployment` + `ClusterIP Service` | Separate pod acting as auth proxy |
| `nginx-proxy-jwt` | `Deployment` + `ClusterIP Service` | Separate pod acting as JWT injector |
| `filebrowser-jwt` | `Deployment` + `ClusterIP Service` | Second FileBrowser instance (JWT mode) |
| `local-playwright` | Not deployed | Dev/test only, never goes to production |

---

### EKS Architecture Diagram

```
                    ┌──────────────────────────────────────────────────────────────┐
                    │                        EKS Cluster                           │
                    │                                                              │
  ┌──────────┐      │  ┌────────────────────────────────────────────────────────┐ │
  │          │HTTPS │  │              AWS Application Load Balancer             │ │
  │  Users   ├──────┼──►         (Ingress Controller / ALB Ingress)             │ │
  │(Browser) │      │  └──────────────────┬──────────────┬──────────────────────┘ │
  └──────────┘      │                     │              │                        │
                    │              /subpath/*        /jwt-app/*                   │
                    │                     │              │                        │
                    │   ┌─────────────────▼──┐   ┌──────▼──────────────────┐    │
                    │   │  nginx-proxy-auth  │   │    nginx-proxy-jwt      │    │
                    │   │  Pod               │   │    Pod                  │    │
                    │   │                    │   │                         │    │
                    │   │  ClusterIP Svc     │   │  ClusterIP Svc          │    │
                    │   │  Port: 80          │   │  Ports: 8081-8084       │    │
                    │   │                    │   │                         │    │
                    │   │  Reads: .htpasswd  │   │  Injects JWT tokens     │    │
                    │   │  (from Secret)     │   │  per port scenario      │    │
                    │   │                    │   │  (from Secret/ConfigMap)│    │
                    │   │  Injects:          │   │                         │    │
                    │   │  X-Username header │   │  Injects:               │    │
                    │   └─────────┬──────────┘   │  X-JWT-Assertion header │    │
                    │             │               └──────┬──────────────────┘    │
                    │             │ (internal DNS)       │ (internal DNS)        │
                    │             │                      │                       │
                    │   ┌─────────▼──────────┐   ┌──────▼──────────────────┐    │
                    │   │   filebrowser      │   │   filebrowser-jwt       │    │
                    │   │   Pod              │   │   Pod                   │    │
                    │   │                    │   │                         │    │
                    │   │  ClusterIP Svc     │   │  ClusterIP Svc          │    │
                    │   │  Port: 8080        │   │  Port: 8080             │    │
                    │   │                    │   │                         │    │
                    │   │  Auth Mode:        │   │  Auth Mode:             │    │
                    │   │  Proxy (X-Username)│   │  JWT (X-JWT-Assertion)  │    │
                    │   │                    │   │                         │    │
                    │   │  Reads config from │   │  Reads config from      │    │
                    │   │  ConfigMap         │   │  ConfigMap              │    │
                    │   └─────────┬──────────┘   └──────┬──────────────────┘    │
                    │             │                      │                       │
                    │             └───────────┬──────────┘                       │
                    │                         │                                  │
                    │             ┌───────────▼──────────────┐                   │
                    │             │   AWS EFS Persistent     │                   │
                    │             │   Volume (PVC)           │                   │
                    │             │                          │                   │
                    │             │  /data/database.db       │                   │
                    │             │  (BoltDB + SQLite)       │                   │
                    │             │                          │                   │
                    │             │  /home/frontend/         │                   │
                    │             │  (browsed files)         │                   │
                    └─────────────┴──────────────────────────┴───────────────────┘

Communication:
  Browser → ALB → nginx-proxy-auth → (X-Username header) → filebrowser Pod
  Browser → ALB → nginx-proxy-jwt  → (X-JWT-Assertion header) → filebrowser-jwt Pod
  All inter-pod traffic uses Kubernetes internal DNS (ClusterIP Services).
  Only the ALB is publicly accessible.
```

### Critical EKS considerations

- **Persistent Volume**: Use **AWS EFS** (not EBS) for the database and file storage — EFS supports `ReadWriteMany` allowing multiple pods and nodes to access the same volume. EBS is `ReadWriteOnce` (single node only).
- **ConfigMaps**: Replace volume-mounted `config.yaml` files with Kubernetes ConfigMaps.
- **Secrets**: Store JWT secrets and `.htpasswd` content in Kubernetes Secrets — never bake credentials into images.
- **Single replica recommended**: Both FileBrowser pods share the same BoltDB file. Running multiple replicas of the same instance without a distributed lock risks database corruption. Use `replicas: 1` unless you implement shared-lock coordination.
- **Health check**: The app exposes `/health` endpoint (already configured in Dockerfile) — use this for Kubernetes `livenessProbe` and `readinessProbe`.

---

## 4. GitHub Workflows — Summary & Necessity

### Release pipeline overview

```
main branch
    │
    ├── create-dev-branch.yaml ──────────► dev/v0.0.0
    │                                           │
    │                              promote-dev-to-beta.yaml
    │                                           │
    │                                      beta/v0.0.0
    │                                           │
    │                           ┌── release_beta.yaml ──► GitHub Pre-release tag
    │                           │
    │                    promote-beta-to-stable.yaml
    │                                           │
    │                                    stable/v0.0.0
    │                                           │
    │                           ┌── release_stable.yaml ──► GitHub Stable release tag
    │                           │                                    │
    │                           │                               tag.yaml
    │                           │                          ┌────────┴────────┐
    │                           │                   Docker Hub/GHCR    GitHub Binaries
    │                           │                   (full + slim)      (GoReleaser)
```

---

### Workflow-by-Workflow Breakdown

#### `regular-tests.yaml`
- **Trigger:** Every pull request to any branch
- **Jobs:** Go unit tests with race detection, Go linting (golangci-lint), Go formatting check, frontend ESLint, frontend Vitest unit tests, i18n translation consistency check
- **Necessary?** YES — critical quality gate. Every PR must pass before merge.

---

#### `pr.yaml`
- **Trigger:** PRs targeting `main`, `dev/*`, `beta/*`, `stable/*`
- **Jobs:**
  - Builds frontend (uploads as artifact)
  - Builds backend binary (uploads as artifact)
  - Runs 10 Playwright E2E test scenarios in parallel (general, proxy, noauth, oidc, sharing, no-config, settings, screenshots, previews, jwt)
  - Builds slim Docker image (validates it builds, does not push)
- **Necessary?** YES — critical. Full integration test suite across all auth modes before any merge.

---

#### `main.yaml`
- **Trigger:** Push to `main` branch (after merge)
- **Jobs:** Builds frontend + backend, runs general Playwright test
- **Necessary?** YES — confirms `main` stays green after every merge.

---

#### `create-dev-branch.yaml`
- **Trigger:** Manual (`workflow_dispatch`) with version input (e.g. `3.1.0`)
- **Jobs:** Creates `dev/v3.1.0` branch from `main`
- **Necessary?** YES if following the same versioned branching strategy.

---

#### `promote-dev-to-beta.yaml`
- **Trigger:** Manual with version input
- **Jobs:** Validates dev branch exists, creates `beta/v3.1.0` from `dev/v3.1.0`
- **Necessary?** YES — controls the promotion gate from development to beta.

---

#### `promote-beta-to-stable.yaml`
- **Trigger:** Manual with version input
- **Jobs:** Validates beta branch exists, creates `stable/v3.1.0` from `beta/v3.1.0`
- **Necessary?** YES — final promotion gate before a stable release.

---

#### `release_beta.yaml`
- **Trigger:** Push to any `beta/v*.*.*` branch
- **Jobs:** Runs Playwright general test, creates a GitHub **pre-release** tag (e.g. `v3.1.0-beta`) with auto-generated release notes
- **Necessary?** YES — automates pre-release creation when beta branch is updated.

---

#### `release_stable.yaml`
- **Trigger:** Push to any `stable/v*.*.*` branch
- **Jobs:** Runs Playwright general test, creates a GitHub **stable release** tag (e.g. `v3.1.0-stable`) marked as latest
- **Necessary?** YES — automates stable release creation.

---

#### `tag.yaml`
- **Trigger:** Push of a version tag matching `v*.*.*` (created automatically by release workflows)
- **Jobs:**
  - `update_tag`: Builds frontend, uses GoReleaser to cross-compile binaries for multiple platforms, attaches them to the GitHub release
  - `push_release_to_registry`: Builds and pushes the **full image** (with ffmpeg + mupdf) to Docker Hub and GHCR for `linux/amd64` and `linux/arm64`
  - `push_slim_release_to_registry`: Builds and pushes the **slim image** (no media tools) to Docker Hub and GHCR for `linux/amd64`, `linux/arm64`, and `linux/arm/v7`
- **Necessary?** YES — critical. This is what actually publishes Docker images and downloadable binaries publicly.

---

#### `update-build-images.yaml`
- **Trigger:** Manual only
- **Jobs:** Rebuilds and publishes `ghcr.io/gtsteffaniak/playwright-base:chromium` — the base image used by all Playwright test containers
- **Necessary?** Only when Chromium or Playwright versions need to be updated. Not needed for regular development.

---

### Necessity Summary Table

| Workflow | Trigger | Necessary? | Skip if... |
|---|---|---|---|
| `regular-tests.yaml` | Every PR | YES | Never |
| `pr.yaml` | PR to main/dev/beta/stable | YES | Never |
| `main.yaml` | Push to main | YES | Never |
| `create-dev-branch.yaml` | Manual | YES | Using a different branching strategy |
| `promote-dev-to-beta.yaml` | Manual | YES | Using a different branching strategy |
| `promote-beta-to-stable.yaml` | Manual | YES | Using a different branching strategy |
| `release_beta.yaml` | Push to beta branch | YES | Not publishing pre-releases |
| `release_stable.yaml` | Push to stable branch | YES | Not publishing stable releases |
| `tag.yaml` | Git tag push | YES | Not publishing to Docker Hub/GHCR |
| `update-build-images.yaml` | Manual | Maintenance only | No Playwright version changes needed |

> **For a private fork deploying to EKS**: You can remove the Docker Hub push steps in `tag.yaml` and replace them with an ECR push. The test workflows (`regular-tests.yaml`, `pr.yaml`, `main.yaml`) should be kept as-is since they are your quality gates.
