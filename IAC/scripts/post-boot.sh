#!/bin/bash
# post-boot.sh — runs on the EC2 host after filebrowser is healthy.
# Drains the Cloudflare Worker write queue (uploads + mutations buffered while
# the app was sleeping) and replays them against the now-live filebrowser API.
#
# Called by: a systemd oneshot service triggered after k3s pod readiness.
# Set up by:  userdata.sh.tpl (written to /usr/local/bin/post-boot.sh)

set -euo pipefail

DOMAIN="storeme.cloudfabric.dev"
APP_URL="http://localhost"
R2_TOKEN_FILE="/data/cloudflare-r2-token"
R2_ACCOUNT_ID_FILE="/data/cloudflare-account-id"
JWT_SECRET_FILE="/data/cloudflare-jwt-secret"  # same value as FB_KEY; read from Secrets Manager
BUCKET="storeme-snapshot"
MAX_WAIT_SECONDS=300

log() { echo "[post-boot] $*"; }

# ─── 1. Wait for filebrowser to be healthy ───────────────────────────────────
log "Waiting for filebrowser to become healthy..."
elapsed=0
until curl -sf --max-time 3 "$APP_URL/health" > /dev/null 2>&1; do
  sleep 5
  elapsed=$((elapsed + 5))
  if [[ $elapsed -ge $MAX_WAIT_SECONDS ]]; then
    log "ERROR: filebrowser did not become healthy in ${MAX_WAIT_SECONDS}s. Exiting."
    exit 1
  fi
done
log "Filebrowser is healthy."

# ─── 2. Check credentials ─────────────────────────────────────────────────────
if [[ ! -f "$R2_TOKEN_FILE" ]] || [[ ! -f "$R2_ACCOUNT_ID_FILE" ]] || [[ ! -f "$JWT_SECRET_FILE" ]]; then
  log "Cloudflare credentials not found — skipping queue drain."
  exit 0
fi

CF_TOKEN=$(cat "$R2_TOKEN_FILE")
CF_ACCOUNT=$(cat "$R2_ACCOUNT_ID_FILE")
JWT_SECRET=$(cat "$JWT_SECRET_FILE")
R2_BASE="https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT}/r2/buckets/${BUCKET}/objects"

# ─── 3. Drain the Worker write queue ─────────────────────────────────────────
# The Worker exposes /_worker/queue-drain which returns all queued KV entries
# and deletes them atomically. We authenticate with the JWT secret as a shared token.
log "Draining Worker write queue..."
QUEUE_RESPONSE=$(curl -sf --max-time 15 \
  -H "X-Worker-Token: ${JWT_SECRET}" \
  "https://${DOMAIN}/_worker/queue-drain")

ITEM_COUNT=$(echo "$QUEUE_RESPONSE" | jq '.items | length')
log "Found ${ITEM_COUNT} queued item(s)."

if [[ "$ITEM_COUNT" -eq 0 ]]; then
  log "Queue empty — nothing to replay."
else
  echo "$QUEUE_RESPONSE" | jq -c '.items[]' | while IFS= read -r item; do
    TYPE=$(echo "$item" | jq -r '.type')
    ID=$(echo "$item"   | jq -r '.id')

    if [[ "$TYPE" == "upload" ]]; then
      FILE_PATH=$(echo "$item" | jq -r '.path')
      CONTENT_TYPE=$(echo "$item" | jq -r '.contentType')

      log "Replaying upload: ${FILE_PATH} (id=${ID})"

      # Download file bytes from R2 staging.
      TMP_FILE="/tmp/queue-${ID}.bin"
      if ! curl -sf --max-time 60 \
          -H "Authorization: Bearer ${CF_TOKEN}" \
          "${R2_BASE}/staging/${ID}/data.bin" \
          -o "$TMP_FILE"; then
        log "WARNING: could not fetch R2 staging object for ${ID} — skipping."
        continue
      fi

      # POST to filebrowser API.
      HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" --max-time 60 \
        -X POST "http://localhost/api/resources${FILE_PATH}?override=true" \
        -H "Content-Type: ${CONTENT_TYPE}" \
        --data-binary "@${TMP_FILE}")

      rm -f "$TMP_FILE"

      if [[ "$HTTP_STATUS" =~ ^2 ]]; then
        log "Upload replayed successfully: ${FILE_PATH} (HTTP ${HTTP_STATUS})"
        # Clean up staging object from R2.
        curl -sf -X DELETE \
          -H "Authorization: Bearer ${CF_TOKEN}" \
          "${R2_BASE}/staging/${ID}/data.bin" || true
      else
        log "WARNING: upload replay failed: ${FILE_PATH} (HTTP ${HTTP_STATUS})"
      fi

    elif [[ "$TYPE" == "mutation" ]]; then
      METHOD=$(echo "$item" | jq -r '.method')
      PATH_QUERY=$(echo "$item" | jq -r '.path')
      BODY=$(echo "$item"   | jq -r '.body // ""')

      log "Replaying mutation: ${METHOD} ${PATH_QUERY} (id=${ID})"

      HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" --max-time 30 \
        -X "$METHOD" "http://localhost${PATH_QUERY}" \
        -H "Content-Type: application/json" \
        --data "$BODY")

      if [[ "$HTTP_STATUS" =~ ^2 ]]; then
        log "Mutation replayed successfully: ${METHOD} ${PATH_QUERY}"
      else
        log "WARNING: mutation replay failed: ${METHOD} ${PATH_QUERY} (HTTP ${HTTP_STATUS})"
      fi
    fi
  done
fi

# ─── 4. Update R2 status to online ──────────────────────────────────────────
STATUS_JSON="{\"status\":\"online\",\"onlineAt\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"
curl -sf --max-time 10 -X PUT \
  -H "Authorization: Bearer ${CF_TOKEN}" \
  -H "Content-Type: application/json" \
  --data "$STATUS_JSON" \
  "${R2_BASE}/snapshot/snapshot-meta.json" \
  && log "R2 status updated to online." \
  || log "WARNING: could not update R2 status."

log "Post-boot complete."
