/**
 * Cloudflare Worker: storeme-proxy
 *
 * Behaviour:
 *   EC2 UP   → transparent pass-through (user sees zero overhead)
 *   EC2 DOWN → JWT-gated snapshot from R2; uploads buffered to R2 staging;
 *              Lambda wake triggered once per cool-down window;
 *              polling JS injected so the browser auto-reloads when real app is live.
 *
 * Security: every R2 response is behind JWT validation — unauthenticated
 * visitors only ever see the static login page.
 */

export interface Env {
  SNAPSHOT_BUCKET: R2Bucket;
  WRITE_QUEUE: KVNamespace;
  FILEBROWSER_JWT_SECRET: string;  // same key filebrowser uses for HS256
  AUTO_ON_LAMBDA_URL: string;      // terraform output: auto_on_function_url
  EC2_ELASTIC_IP: string;          // terraform output: elastic_ip
  LAMBDA_INVOKE_SECRET: string;    // shared token — from Secrets Manager fbstoreme/app → lambda_invoke_secret
}

// cfCache is a Cloudflare Workers extension not present in the standard
// CacheStorage type. Cast once here so every usage below stays clean.
const cfCache = (caches as unknown as { default: Cache }).default;

// ─── Constants ────────────────────────────────────────────────────────────────

const WAKE_COOLDOWN_SECONDS = 120;   // don't spam Lambda
const HEALTH_CACHE_SECONDS  = 15;    // cache EC2 health result at each CF PoP
const FILEBROWSER_COOKIE    = "filebrowser_quantum_jwt"; // filebrowser Quantum session cookie name

// ─── Entry point ──────────────────────────────────────────────────────────────

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(request.url);

    // Internal Worker endpoint: EC2 post-boot script calls this to drain the
    // write queue and signal that the app is online again.
    if (url.pathname === "/_worker/queue-drain" && request.method === "GET") {
      return handleQueueDrain(request, env);
    }

    const ec2Up = await isEC2Up(env.EC2_ELASTIC_IP, ctx);

    if (ec2Up) {
      // Attempt proxy. If the EC2 is mid-shutdown (health cache is stale),
      // the connection will be refused. Fall through to snapshot mode instead
      // of surfacing a raw Cloudflare error to the user.
      try {
        const proxyResp = await proxyToEC2(request, env.EC2_ELASTIC_IP);
        // A 502/504 from Traefik also means the pod is gone — treat as down.
        if (proxyResp.status !== 502 && proxyResp.status !== 504) {
          return proxyResp;
        }
        // Invalidate the cached health status so the next request re-probes.
        ctx.waitUntil(cfCache.delete(
          new Request("https://ec2-health-cache.internal/status")
        ));
      } catch {
        // Connection refused / timeout — EC2 went down between health check and proxy.
        ctx.waitUntil(cfCache.delete(
          new Request("https://ec2-health-cache.internal/status")
        ));
      }
      // Fall through to snapshot mode below.
    }

    // Wake EC2 on every request while it is down (rate-limited by KV cooldown).
    ctx.waitUntil(triggerWakeIfNeeded(env));

    // /health must return 503 regardless of auth so the polling JS in the wakeup
    // page keeps waiting instead of treating the wakeup HTML (200) as "EC2 ready".
    if (url.pathname === "/health" || url.pathname === "/api/health") {
      return new Response(JSON.stringify({ status: "starting", retryAfterSeconds: 30 }), {
        status:  503,
        headers: { "Content-Type": "application/json", "Retry-After": "30" },
      });
    }

    // All other paths: validate session before showing snapshot content.
    const jwt = extractJWT(request);
    const authenticated = jwt ? await validateJWT(jwt, env.FILEBROWSER_JWT_SECRET) : false;

    if (!authenticated) {
      return serveLoginPage(env);
    }

    return serveOfflineResponse(request, url, env);
  },
} satisfies ExportedHandler<Env>;

// ─── EC2 health check ────────────────────────────────────────────────────────

async function isEC2Up(ip: string, ctx: ExecutionContext): Promise<boolean> {
  const cacheKey = new Request(`https://ec2-health-cache.internal/status`);
  const cached = await cfCache.match(cacheKey);
  if (cached) {
    return (await cached.text()) === "up";
  }

  let up = false;
  try {
    // Use EC2_ELASTIC_IP as a grey-cloud hostname (origin.storeme.cloudfabric.dev)
    // not a raw IP. Cloudflare Workers intercept requests to orange-cloud origins
    // even when fetching by IP+Host header, returning 403. Grey-cloud DNS bypasses
    // this by routing directly to EC2 without Cloudflare proxy interception.
    const resp = await fetch(`http://${ip}/health`, {
      signal:   AbortSignal.timeout(3000),
      redirect: "manual",
    });
    up = resp.ok || (resp.status >= 300 && resp.status < 400);
    console.log(`[health] probed http://${ip}/health → status=${resp.status} up=${up}`);
  } catch (err) {
    up = false;
    console.error(`[health] probe failed for http://${ip}/health → ${err}`);
  }

  const statusResp = new Response(up ? "up" : "down", {
    headers: { "Cache-Control": `max-age=${HEALTH_CACHE_SECONDS}` },
  });
  ctx.waitUntil(cfCache.put(cacheKey, statusResp));
  return up;
}

// ─── Transparent proxy ────────────────────────────────────────────────────────

async function proxyToEC2(request: Request, ip: string): Promise<Response> {
  const url = new URL(request.url);
  const originUrl = `http://${ip}${url.pathname}${url.search}`;

  const headers = new Headers(request.headers);
  headers.set("X-Forwarded-For",   request.headers.get("CF-Connecting-IP") ?? "");
  headers.set("X-Forwarded-Proto", "https");
  headers.set("X-Forwarded-Host",  url.hostname);

  const resp = await fetch(originUrl, {
    method:  request.method,
    headers,
    body:    ["GET", "HEAD"].includes(request.method) ? undefined : request.body,
  });

  // Filebrowser Quantum sets Set-Cookie Domain to the pod's internal IP.
  // Browsers reject cookies whose domain doesn't match the request origin,
  // so rewrite it to the public hostname before returning to the client.
  const setCookie = resp.headers.get("Set-Cookie");
  if (setCookie && setCookie.includes("Domain=")) {
    const newHeaders = new Headers(resp.headers);
    newHeaders.set("Set-Cookie", setCookie.replace(/;\s*Domain=[^;]*/i, `; Domain=${url.hostname}`));
    return new Response(resp.body, { status: resp.status, statusText: resp.statusText, headers: newHeaders });
  }

  return resp;
}

// ─── JWT validation (HS256) ──────────────────────────────────────────────────

function extractJWT(request: Request): string | null {
  // Cookie takes priority; fall back to Authorization Bearer header.
  const cookie = request.headers.get("Cookie") ?? "";
  const match  = cookie.match(new RegExp(`(?:^|;\\s*)${FILEBROWSER_COOKIE}=([^;]+)`));
  if (match) return match[1];

  const auth = request.headers.get("Authorization") ?? "";
  if (auth.startsWith("Bearer ")) return auth.slice(7);

  return null;
}

async function validateJWT(token: string, secret: string): Promise<boolean> {
  try {
    const parts = token.split(".");
    if (parts.length !== 3) return false;

    const [headerB64, payloadB64, sigB64] = parts;
    const enc = new TextEncoder();

    const key = await crypto.subtle.importKey(
      "raw",
      enc.encode(secret),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["verify"],
    );

    const sigBytes  = base64UrlDecode(sigB64);
    const dataBytes = enc.encode(`${headerB64}.${payloadB64}`);
    // Cast to ArrayBuffer: TypeScript's lib.dom types are stricter than the
    // Cloudflare Workers runtime, which accepts Uint8Array directly here.
    const valid     = await crypto.subtle.verify("HMAC", key, sigBytes.buffer as ArrayBuffer, dataBytes);
    if (!valid) return false;

    // Check token expiry.
    const payload = JSON.parse(
      new TextDecoder().decode(base64UrlDecode(payloadB64)),
    ) as { exp?: number };
    return !payload.exp || payload.exp > Date.now() / 1000;
  } catch {
    return false;
  }
}

function base64UrlDecode(s: string): Uint8Array {
  const b64 = s.replace(/-/g, "+").replace(/_/g, "/").padEnd(
    s.length + (4 - (s.length % 4)) % 4, "=",
  );
  const bin = atob(b64);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

// ─── Login page (unauthenticated cold-start visitors) ─────────────────────────

async function serveLoginPage(env: Env): Promise<Response> {
  // Serve the real filebrowser login page from R2 so the user can log in.
  // Once they submit credentials we'll be in pass-through mode (EC2 may be up
  // by then) or we'll return a 503 so the browser retries after EC2 boots.
  const obj = await env.SNAPSHOT_BUCKET.get("ui/index.html");
  if (obj) {
    return new Response(obj.body, {
      headers: {
        "Content-Type": "text/html; charset=utf-8",
        "Cache-Control": "no-store",
      },
    });
  }

  // Fallback if no snapshot yet: minimal wake-up page.
  return new Response(wakeUpPage(), {
    headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" },
  });
}

// ─── Offline responses (authenticated user, EC2 down) ────────────────────────

async function serveOfflineResponse(
  request: Request,
  url: URL,
  env: Env,
): Promise<Response> {
  const method = request.method.toUpperCase();
  const path   = url.pathname;

  // ── File uploads → buffer in R2 staging + KV queue ──────────────────────
  if (method === "POST" && path.startsWith("/api/resources/")) {
    return handleBufferedUpload(request, url, env);
  }

  // ── Mutations (delete, rename, move) → queue in KV ───────────────────────
  if (["DELETE", "PATCH", "PUT"].includes(method) && path.startsWith("/api/")) {
    return handleBufferedMutation(request, url, env);
  }

  // ── Root → inject snapshot UI + polling JS ────────────────────────────────
  if (method === "GET" && (path === "/" || path === "/index.html")) {
    return serveSnapshotUI(env);
  }

  // ── Cached API: file tree listing ─────────────────────────────────────────
  if (method === "GET" && path.startsWith("/api/resources")) {
    return serveR2JSON(env, "snapshot/file-tree.json");
  }

  // ── Static assets: let browser use its own cache; 503 if not cached ───────
  if (method === "GET" && (path.startsWith("/static/") || path.endsWith(".js") || path.endsWith(".css"))) {
    return new Response("App warming up — reload in ~30s", {
      status: 503,
      headers: { "Retry-After": "30", "Cache-Control": "no-store" },
    });
  }

  // ── Health endpoint: tell the browser how long to wait ───────────────────
  if (path === "/health" || path === "/api/health") {
    return new Response(JSON.stringify({ status: "starting", retryAfterSeconds: 30 }), {
      status: 503,
      headers: { "Content-Type": "application/json", "Retry-After": "30" },
    });
  }

  // ── Everything else → 503 with JSON ──────────────────────────────────────
  return new Response(
    JSON.stringify({ error: "App is starting up", retryAfterSeconds: 180 }),
    {
      status: 503,
      headers: { "Content-Type": "application/json", "Retry-After": "180" },
    },
  );
}

// ─── Snapshot UI with polling JS ─────────────────────────────────────────────

async function serveSnapshotUI(env: Env): Promise<Response> {
  const obj = await env.SNAPSHOT_BUCKET.get("ui/index.html");
  const html = obj
    ? await obj.text()
    : wakeUpPage();

  // Inject polling script before </body> so the page auto-reloads when EC2 is live.
  const withPolling = html.includes("</body>")
    ? html.replace("</body>", `${pollingScript()}</body>`)
    : html + pollingScript();

  return new Response(withPolling, {
    headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" },
  });
}

function pollingScript(): string {
  return `
<script>
(function() {
  var banner = document.createElement('div');
  banner.id  = '_storeme_banner';
  banner.style.cssText = [
    'position:fixed','bottom:16px','right:16px','z-index:99999',
    'background:#1a1a2e','color:#e0e0e0','padding:10px 18px',
    'border-radius:8px','font:13px/1.4 system-ui,sans-serif',
    'box-shadow:0 4px 16px rgba(0,0,0,.4)',
  ].join(';');
  banner.textContent = '⏳ App is warming up…';
  document.body.appendChild(banner);

  var started = Date.now();
  var interval = setInterval(function() {
    fetch('/health').then(function(r) {
      if (r.ok) {
        clearInterval(interval);
        banner.textContent = '✅ Ready — reloading…';
        setTimeout(function() { window.location.reload(true); }, 800);
      } else {
        var elapsed = Math.floor((Date.now() - started) / 1000);
        var msg;
        if (elapsed < 45) {
          // Normal hibernation resume — show countdown
          msg = '⏳ App is warming up… (~' + Math.max(30 - elapsed, 5) + 's remaining)';
        } else {
          // Instance was still stopping when wake was triggered — show elapsed
          var m = Math.floor(elapsed / 60), s = elapsed % 60;
          msg = '⏳ App is starting… (' + m + 'm ' + (s < 10 ? '0' : '') + s + 's elapsed)';
        }
        banner.textContent = msg;
      }
    }).catch(function() {});
  }, 3000);
})();
</script>`;
}

// ─── R2 helpers ───────────────────────────────────────────────────────────────

async function serveR2JSON(env: Env, key: string): Promise<Response> {
  const obj = await env.SNAPSHOT_BUCKET.get(key);
  if (!obj) {
    return new Response(JSON.stringify({ items: [] }), {
      headers: { "Content-Type": "application/json" },
    });
  }
  return new Response(obj.body, {
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

// ─── Buffered upload ──────────────────────────────────────────────────────────

async function handleBufferedUpload(
  request: Request,
  url: URL,
  env: Env,
): Promise<Response> {
  const id       = crypto.randomUUID();
  const filePath = decodeURIComponent(url.pathname.replace("/api/resources/", "/"));
  const jwt      = extractJWT(request);

  // Store file bytes in R2.
  const body = await request.arrayBuffer();
  await env.SNAPSHOT_BUCKET.put(`staging/${id}/data.bin`, body, {
    httpMetadata: { contentType: request.headers.get("Content-Type") ?? "application/octet-stream" },
  });

  // Queue metadata in KV (TTL: 24 hours to avoid stale queues).
  await env.WRITE_QUEUE.put(
    `queue:${id}`,
    JSON.stringify({
      id,
      type:         "upload",
      path:         filePath,
      contentType:  request.headers.get("Content-Type") ?? "application/octet-stream",
      queriedAt:    new Date().toISOString(),
      jwtPresent:   !!jwt,
    }),
    { expirationTtl: 86400 },
  );

  return new Response(
    JSON.stringify({ queued: true, id, message: "Upload queued — will be applied when the app starts." }),
    {
      status:  202,
      headers: { "Content-Type": "application/json" },
    },
  );
}

// ─── Buffered mutation (delete / rename / move) ───────────────────────────────

async function handleBufferedMutation(
  request: Request,
  url: URL,
  env: Env,
): Promise<Response> {
  const id   = crypto.randomUUID();
  const body = await request.text();

  await env.WRITE_QUEUE.put(
    `queue:${id}`,
    JSON.stringify({
      id,
      type:      "mutation",
      method:    request.method,
      path:      url.pathname + url.search,
      body,
      queriedAt: new Date().toISOString(),
    }),
    { expirationTtl: 86400 },
  );

  return new Response(
    JSON.stringify({ queued: true, id, message: "Operation queued — will be applied when the app starts." }),
    {
      status:  202,
      headers: { "Content-Type": "application/json" },
    },
  );
}

// ─── Wake trigger ─────────────────────────────────────────────────────────────

async function triggerWakeIfNeeded(env: Env): Promise<void> {
  try {
    const flag = await env.WRITE_QUEUE.get("wake:last_triggered");
    if (flag) {
      console.log("[wake] cooldown active, skipping Lambda call");
      return;
    }

    if (!env.AUTO_ON_LAMBDA_URL) {
      console.error("[wake] AUTO_ON_LAMBDA_URL secret is not set");
      return;
    }

    await env.WRITE_QUEUE.put("wake:last_triggered", new Date().toISOString(), {
      expirationTtl: WAKE_COOLDOWN_SECONDS,
    });

    console.log("[wake] calling Lambda auto_on:", env.AUTO_ON_LAMBDA_URL);
    const resp = await fetch(env.AUTO_ON_LAMBDA_URL.trim(), {
      method:  "POST",
      headers: { "X-Invoke-Token": env.LAMBDA_INVOKE_SECRET.trim() },
    });
    console.log("[wake] Lambda responded:", resp.status);
  } catch (err) {
    console.error("[wake] error in triggerWakeIfNeeded:", err);
  }
}

// ─── Queue drain endpoint (called by post-boot.sh on EC2) ────────────────────

async function handleQueueDrain(request: Request, env: Env): Promise<Response> {
  // Require a shared secret header to prevent unauthenticated drains.
  // post-boot.sh sends: X-Worker-Token: <same value as FILEBROWSER_JWT_SECRET>
  const token = request.headers.get("X-Worker-Token");
  if (!token || token !== env.FILEBROWSER_JWT_SECRET) {
    return new Response("Forbidden", { status: 403 });
  }

  const list = await env.WRITE_QUEUE.list({ prefix: "queue:" });
  const items: unknown[] = [];

  for (const key of list.keys) {
    const value = await env.WRITE_QUEUE.get(key.name);
    if (value) {
      items.push(JSON.parse(value));
      await env.WRITE_QUEUE.delete(key.name);
    }
  }

  return new Response(JSON.stringify({ items }), {
    headers: { "Content-Type": "application/json" },
  });
}

// ─── Fallback page ────────────────────────────────────────────────────────────

function wakeUpPage(): string {
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>StoreMe — Starting up</title>
<style>
  *{box-sizing:border-box;margin:0;padding:0}
  body{min-height:100vh;display:flex;align-items:center;justify-content:center;
       background:#0f0f1a;color:#e0e0e0;font-family:system-ui,sans-serif}
  .card{text-align:center;padding:48px 40px;background:#1a1a2e;
        border-radius:16px;box-shadow:0 8px 32px rgba(0,0,0,.5);max-width:360px}
  h1{font-size:1.5rem;margin-bottom:.5rem}
  p{color:#aaa;margin-bottom:1.5rem;font-size:.95rem}
  .dot{display:inline-block;width:10px;height:10px;border-radius:50%;
       background:#4f8ef7;margin:0 4px;animation:bounce 1.2s infinite}
  .dot:nth-child(2){animation-delay:.2s}
  .dot:nth-child(3){animation-delay:.4s}
  @keyframes bounce{0%,80%,100%{transform:translateY(0)}40%{transform:translateY(-12px)}}
</style>
</head>
<body>
<div class="card">
  <h1>StoreMe</h1>
  <p>App is waking up from hibernation…</p>
  <div><span class="dot"></span><span class="dot"></span><span class="dot"></span></div>
</div>
${pollingScript()}
</body>
</html>`;
}
