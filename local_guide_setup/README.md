# Local Development Setup

## How It Runs When Deployed (Production)

In production there are no extra tools — just a single Go binary serving everything:

```
./filebrowser
```

The Docker build (`_docker/Dockerfile`) does three things at build time:
1. **Compiles the Go backend** into a single static binary (`go build -tags mupdf,musl` + `upx` compression)
2. **Builds the frontend** (`npm run build:docker`) into static files
3. **Copies the frontend dist** into the image at `./http/dist/` — the binary serves it directly

At runtime the container starts with `ENTRYPOINT ["./filebrowser"]` — no Vite, no air, no watch processes. Config and database paths come from environment variables:

| Env var | Production value |
|---------|-----------------|
| `FILEBROWSER_CONFIG` | `/data/config.yaml` (mounted from Kubernetes ConfigMap) |
| `FILEBROWSER_DATABASE` | `/data/database.db` (on EBS-backed PersistentVolume) |

The ConfigMap holds the full `config.yaml`. The binary reads it on startup, opens the bolt database, and begins serving on port 80.

**Contrast with local dev:**

| | Local (`make dev`) | Production (container) |
|--|---|---|
| Backend | `air` watches Go files, rebuilds on change | Pre-compiled static binary |
| Frontend | `vite --watch` rebuilds to disk | Pre-built, embedded in image |
| Config | `backend/test_config.yaml` | ConfigMap → `/data/config.yaml` |
| Database | `./data/database.db` (local file) | EBS volume → `/data/database.db` |
| Port | 8080 (dev config) | 80 |

---

## Prerequisites

| Tool | Version | Notes |
|------|---------|-------|
| Go | 1.25+ | [golang.org](https://golang.org/dl/) |
| Node.js | 20+ | [nodejs.org](https://nodejs.org/) |
| npm | 9+ | Included with Node.js |
| Git for Windows | any | [git-scm.com](https://git-scm.com/download/win) — **required on Windows, installs Git Bash** |

Optional (for media previews):
- **ffmpeg** — video thumbnails
- **Docker Desktop** — for Docker Compose setup

### Windows: Git Bash is required

The Makefile uses bash syntax and will not work in PowerShell or CMD. If you see `make: command not found` or `make is not recognized`, you are in the wrong terminal.

**Step 1** — Install [Git for Windows](https://git-scm.com/download/win) if you haven't already. This installs Git Bash.

**Step 2** — Open **Git Bash** (not PowerShell, not CMD):
- Search "Git Bash" in the Start menu, or
- Right-click any folder → "Open Git Bash here"

**Step 3** — Verify `make` is available inside Git Bash:
```bash
make --version
# Should print: GNU Make 4.x.x
```

If `make --version` still fails inside Git Bash, add it to PATH manually:
```bash
# Run this once inside Git Bash
echo 'export PATH=$PATH:"/C/Program Files/Git/usr/bin"' >> ~/.bashrc
source ~/.bashrc
make --version
```

All commands in this guide must be run from **Git Bash**.

---

## Quick Start (Recommended)

```bash
# 1. Clone the repo
git clone https://github.com/your-org/filebrowser.git
cd filebrowser

# 2. Install dependencies and generate dev config
make setup

# 3. Start backend + frontend with hot-reload
make dev
```

`make dev` starts both the Go backend (via `air`) and the Vite frontend watcher in the background. Changes to Go files restart the server automatically; changes to frontend files rebuild instantly.

Open: **http://localhost:80**  
Default credentials: `admin` / `admin`

---

## Manual Start (Step by Step)

Use this if you want to run the backend and frontend separately (e.g. to see logs from each independently).

**Before starting:** you must have completed `make setup` at least once. If you have not, stop and run it now:
```bash
# From the repo root
make setup
```
`make setup` installs Go tooling (`air`), runs `npm install` in `frontend/`, and generates `backend/test_config.yaml` with paths that work on your local machine. Without it, the next steps will fail.

---

### Step 1 — Start the backend

Open a terminal. Navigate to the **repo root** (not `backend/`):

```bash
cd /path/to/filebrowser   # repo root, where the makefile lives
make run
```

What this does:
- Sets `FILEBROWSER_CONFIG=backend/test_config.yaml` before starting
- Compiles and runs `backend/main.go`
- Creates `backend/data/` directory with the bolt database on first run
- Starts the HTTP server on **port 8080**

> ⚠️ Do NOT run `go run main.go` or `cd backend && go run main.go` directly.  
> Without `FILEBROWSER_CONFIG` the app will find the wrong config and crash with:  
> `[FATAL] error parsing YAML data: mapping key "server" already defined`

Wait until you see this line before proceeding:
```
[INFO ] Listening on :8080
```

---

### Step 2 — Build the frontend (separate terminal)

Open a **second terminal**. Navigate to the `frontend/` directory:

```bash
cd /path/to/filebrowser/frontend
```

If this is the first time (or after pulling new changes):
```bash
npm install
```

Then start the watcher:
```bash
npm run watch
```

What this does:
- Watches all files under `frontend/src/` for changes
- On every save, rebuilds and writes output to `backend/http/dist/`
- The backend (already running in Step 1) serves `backend/http/dist/` as the UI

Wait until you see Vite print `built in Xms` before opening the browser.

---

### Step 3 — Open the app

Open your browser and go to:
```
http://localhost:8080
```

Default credentials:
- **Username:** `admin`
- **Password:** `admin`

---

### Step 4 — Verify everything is wired up

| What to check | Expected result |
|---|---|
| Browser loads the login page | ✅ Frontend built successfully and backend is serving it |
| Login with `admin` / `admin` succeeds | ✅ Database initialized, auth working |
| Files pane shows a directory listing | ✅ Source path in `test_config.yaml` is readable |
| Edit a `.vue` file and save | ✅ Vite rebuilds; hard-refresh browser to see change |
| Edit a `.go` file and save | ✅ Only reflects after restarting `make run` (use `make dev` for auto-reload) |

---

## Configuration

### Default Config

`backend/config.yaml` is the main config file. Key settings for local dev:

```yaml
server:
  port: 80              # Change to 8080 if port 80 requires root on Linux/Mac
  baseURL: "/"
  databaseType: "bolt"  # File-based DB, no setup needed
  database: "/data/database.db"
  sources:
    - path: "/srv"      # Directory exposed in the file browser
```

### Dev Config (`test_config.yaml`)

`make setup` auto-generates `backend/test_config.yaml` with paths pointing to local directories:

```yaml
server:
  port: 8080
  database: "./data/database.db"
  sources:
    - path: "./data/files"   # Local test files directory
```

`make dev` uses this config automatically via `FILEBROWSER_CONFIG=test_config.yaml`.

### Useful Environment Variables

| Variable | Description |
|----------|-------------|
| `FILEBROWSER_CONFIG` | Path to config file |
| `FILEBROWSER_DATABASE` | Override database path |
| `FILEBROWSER_DEVMODE=true` | Enable debug logging |
| `FILEBROWSER_ADMIN_PASSWORD` | Override admin password at startup |

---

## Docker Compose Setup

For a fully self-contained local environment (includes PostgreSQL if needed):

```bash
cd _docker
docker compose up filebrowser
```

Available services in `_docker/docker-compose.yaml`:

| Service | Description |
|---------|-------------|
| `filebrowser` | Main app with hot-reload |
| `filebrowser-jwt` | JWT auth variant |
| `postgres` | PostgreSQL (for postgres backend testing) |
| `nginx-proxy-auth` | Proxy auth test setup |

---

## Common Development Commands

```bash
make setup          # Install deps + generate dev config (run once)
make dev            # Start with hot-reload (backend + frontend)
make run            # Start without hot-reload
make build          # Build production binary + frontend
make build-backend  # Build backend only
make check-all      # Run linter + tests
make test-backend   # Go tests with race detection
make test-frontend  # Frontend unit tests
```

### Frontend Only

```bash
cd frontend
npm run build       # Production build
npm run lint        # Check linting
npm run lint:fix    # Auto-fix lint issues
npm run typecheck   # TypeScript type check
npm run test        # Unit tests
```

---

## Project Structure

```
filebrowser/
├── backend/
│   ├── main.go              # Entry point
│   ├── config.yaml          # Default config
│   ├── test_config.yaml     # Dev config (generated by make setup)
│   ├── cmd/                 # CLI + server initialization
│   ├── http/                # HTTP handlers + routes
│   │   └── dist/            # Built frontend (output of npm run build/watch)
│   ├── database/            # DB adapters (bolt, sqlite, postgres)
│   └── .air.toml            # Hot-reload config
├── frontend/
│   ├── src/
│   │   ├── api/             # Axios API client
│   │   ├── components/      # Vue components
│   │   ├── views/           # Page-level views
│   │   ├── store/           # State management
│   │   ├── router/          # Vue Router
│   │   └── i18n/            # Translations (en.json is master)
│   ├── vite.config.ts       # Build config
│   └── package.json         # Dependencies (Node 20+, npm 9+)
├── _docker/
│   ├── Dockerfile           # Production image (with ffmpeg + mupdf)
│   ├── Dockerfile.slim      # Lightweight image
│   └── docker-compose.yaml  # Local compose setup
├── IAC/                     # AWS infrastructure (Terraform)
├── makefile                 # Build automation
└── CONTRIBUTING.md          # Detailed contribution guide
```

---

## Troubleshooting

### Port 80 permission denied (Linux/Mac)
Change the port in `backend/test_config.yaml`:
```yaml
server:
  port: 8080
```

### `air` not found
```bash
go install github.com/air-verse/air@latest
```
Ensure `$GOPATH/bin` is in your `PATH`.

### Frontend changes not showing
Make sure `npm run watch` is running in the `frontend/` directory. The backend serves from `backend/http/dist/` — if that directory is empty, run `npm run build` once first.

### Database locked error
Delete the dev database and restart:
```bash
rm backend/data/database.db
make dev
```

### `error parsing YAML data: mapping key "server" already defined`
You ran `go run main.go` directly without setting `FILEBROWSER_CONFIG`. The app picked up a wrong config file. Fix:
```bash
make setup   # generate test_config.yaml
make run     # sets FILEBROWSER_CONFIG automatically
```

### `make: command not found` or `make is not recognized` (Windows)
You are running in PowerShell or CMD. Switch to **Git Bash**:
1. Search "Git Bash" in the Start menu and open it
2. Navigate to the repo: `cd /c/path/to/filebrowser`
3. Re-run the command

If Git Bash is open but `make` still fails, Git for Windows may not have bundled it. Fix:
```bash
echo 'export PATH=$PATH:"/c/Program Files/Git/usr/bin"' >> ~/.bashrc
source ~/.bashrc
make --version
```
