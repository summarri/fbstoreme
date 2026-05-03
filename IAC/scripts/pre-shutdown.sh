#!/bin/bash
# pre-shutdown.sh — runs as the k8s preStop lifecycle hook before hibernation.
# Captures a snapshot of the current file tree and app UI to Cloudflare R2 so
# the Worker can serve them while the EC2 is sleeping.
#
# Called by: k8s lifecycle.preStop hook (runs inside the filebrowser container)
# Timeout:   k8s allows up to terminationGracePeriodSeconds (default 30s) for
#            preStop + SIGTERM. Keep this script fast (< 20s).

set -euo pipefail

DOMAIN="storeme.cloudfabric.dev"
R2_ACCOUNT_ID_FILE="/data/cloudflare-account-id"
R2_TOKEN_FILE="/data/cloudflare-r2-token"
BUCKET="storeme-snapshot"
SNAPSHOT_DIR="/tmp/snapshot"

mkdir -p "$SNAPSHOT_DIR"

# ─── 1. Capture file tree from the running app ───────────────────────────────
echo "[pre-shutdown] Capturing file tree..."
# Request the root listing recursively (max 2 levels to stay fast).
if curl -sf --max-time 5 "http://localhost/api/resources/" \
       -H "Cookie: $(cat /data/bootstrap-cookie 2>/dev/null || echo '')" \
       -o "$SNAPSHOT_DIR/file-tree.json"; then
  echo "[pre-shutdown] File tree captured ($(wc -c < "$SNAPSHOT_DIR/file-tree.json") bytes)."
else
  # Fall back to an empty listing rather than failing the whole hook.
  echo '{"items":[]}' > "$SNAPSHOT_DIR/file-tree.json"
  echo "[pre-shutdown] WARNING: could not capture live file tree; using empty fallback."
fi

# ─── 2. Capture app UI shell (index.html) ────────────────────────────────────
echo "[pre-shutdown] Capturing UI shell..."
if curl -sf --max-time 5 "http://localhost/" -o "$SNAPSHOT_DIR/index.html"; then
  echo "[pre-shutdown] UI shell captured."
else
  echo "[pre-shutdown] WARNING: could not capture UI shell."
fi

# ─── 3. Write snapshot metadata ──────────────────────────────────────────────
cat > "$SNAPSHOT_DIR/snapshot-meta.json" <<JSON
{
  "status": "offline",
  "snapshotAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "host": "$(hostname)"
}
JSON

# ─── 4. Upload to Cloudflare R2 via REST API ─────────────────────────────────
# Credentials are stored on the data volume by the bootstrap script.
# If they're missing (e.g., first boot before bootstrap ran), skip gracefully.
if [[ ! -f "$R2_TOKEN_FILE" ]] || [[ ! -f "$R2_ACCOUNT_ID_FILE" ]]; then
  echo "[pre-shutdown] R2 credentials not found — skipping R2 upload."
  exit 0
fi

CF_TOKEN=$(cat "$R2_TOKEN_FILE")
CF_ACCOUNT=$(cat "$R2_ACCOUNT_ID_FILE")
BASE_URL="https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT}/r2/buckets/${BUCKET}/objects"

upload_to_r2() {
  local local_path="$1"
  local r2_key="$2"
  local content_type="${3:-application/octet-stream}"

  curl -sf --max-time 30 -X PUT \
    -H "Authorization: Bearer ${CF_TOKEN}" \
    -H "Content-Type: ${content_type}" \
    --data-binary "@${local_path}" \
    "${BASE_URL}/${r2_key}" \
    && echo "[pre-shutdown] Uploaded: ${r2_key}" \
    || echo "[pre-shutdown] WARNING: failed to upload ${r2_key}"
}

upload_to_r2 "$SNAPSHOT_DIR/file-tree.json" "snapshot/file-tree.json"   "application/json"
upload_to_r2 "$SNAPSHOT_DIR/snapshot-meta.json" "snapshot/snapshot-meta.json" "application/json"

if [[ -f "$SNAPSHOT_DIR/index.html" ]]; then
  upload_to_r2 "$SNAPSHOT_DIR/index.html" "ui/index.html" "text/html; charset=utf-8"
fi

echo "[pre-shutdown] Snapshot complete."
