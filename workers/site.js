const TOKEN_TTL_MS = 300_000;
const GRANT_TTL_SECONDS = 300;
const IDLE_TTL_SECONDS = 300;
const RATE_WINDOW_SECONDS = 60;
const START_RATE_LIMIT = 12;
const CONFIG_RATE_LIMIT = 40;
const VERIFY_RATE_LIMIT = 12;
const GRANT_COOKIE = "takt_visit";
const ALLOWED_HOSTNAMES = new Set(["takt-it.com", "www.takt-it.com"]);
const SITEVERIFY_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify";
const AASA_PATH = "/.well-known/apple-app-site-association";
const OPEN_PATHS = new Set([
  "/styles.css",
  "/site.js",
  "/favicon.svg",
  "/mark/takt-mark-light.png",
  "/mark/takt-mark-dark.png",
  "/challenge.html",
  "/taktdock/",
  "/magsafe/",
  "/privacy/",
]);
const FALLBACK_CHALLENGE = `<!DOCTYPE html>
<html lang="en" data-appearance="light">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Confirm this visit — Takt</title>
  <meta name="theme-color" content="#f5f5f7" />
  <link rel="icon" href="/favicon.svg" type="image/svg+xml" />
  <link rel="stylesheet" href="/styles.css" />
</head>
<body data-visit-challenge="true" class="visit-locked">
  <div class="visit-gate" id="visitGate" role="dialog" aria-modal="true" aria-labelledby="visitGateTitle">
    <div class="visit-gate-card">
      <p id="visitGateTitle">Confirm this visit</p>
      <div id="turnstileWidget" class="turnstile-slot"></div>
      <p class="turnstile-status" id="turnstileStatus">Checking this visit.</p>
    </div>
  </div>
  <script src="/site.js"></script>
</body>
</html>`;

const CONTENT_SECURITY_POLICY =
  "default-src 'none'; script-src 'self' https://challenges.cloudflare.com; style-src 'self' https://challenges.cloudflare.com; img-src 'self' blob: https://challenges.cloudflare.com; font-src 'self'; connect-src 'self' https://challenges.cloudflare.com; frame-src https://challenges.cloudflare.com; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; object-src 'none'; upgrade-insecure-requests";
const SECURITY_HEADERS = {
  "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
  "Content-Security-Policy": CONTENT_SECURITY_POLICY,
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
  "Referrer-Policy": "no-referrer",
  "Permissions-Policy":
    "accelerometer=(), camera=(), geolocation=(), gyroscope=(), magnetometer=(), microphone=(), payment=(), usb=()",
  "Cross-Origin-Opener-Policy": "same-origin",
  "Cross-Origin-Resource-Policy": "same-origin",
};

function json(body, status, extraHeaders) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      ...SECURITY_HEADERS,
      ...(extraHeaders || {}),
    },
  });
}

function allowedHostname(hostname) {
  return ALLOWED_HOSTNAMES.has(String(hostname || "").toLowerCase());
}

function clientIp(request) {
  return request.headers.get("CF-Connecting-IP") || "unknown";
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function hmacHex(secret, value) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value));
  return [...new Uint8Array(signature)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

function readCookie(request, name) {
  const header = request.headers.get("Cookie") || "";
  for (const part of header.split(";")) {
    const trimmed = part.trim();
    if (trimmed.startsWith(name + "=")) return trimmed.slice(name.length + 1);
  }
  return "";
}

async function grantCookieValid(request, env) {
  const secret = env.TURNSTILE_SECRET;
  if (!secret) return false;
  const raw = readCookie(request, GRANT_COOKIE);
  const split = raw.indexOf(".");
  if (split < 1) return false;
  const expiresAt = Number(raw.slice(0, split));
  const signature = raw.slice(split + 1);
  if (!Number.isFinite(expiresAt) || expiresAt <= Date.now() || !signature) return false;
  const expected = await hmacHex(secret, String(expiresAt));
  if (expected.length !== signature.length) return false;
  let mismatch = 0;
  for (let i = 0; i < expected.length; i += 1) {
    mismatch |= expected.charCodeAt(i) ^ signature.charCodeAt(i);
  }
  return mismatch === 0;
}

async function issueGrantCookie(env) {
  const expiresAt = Date.now() + GRANT_TTL_SECONDS * 1000;
  const signature = await hmacHex(env.TURNSTILE_SECRET, String(expiresAt));
  return {
    expiresAt,
    cookie:
      GRANT_COOKIE +
      "=" +
      expiresAt +
      "." +
      signature +
      "; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=" +
      GRANT_TTL_SECONDS,
  };
}

async function tokenAlreadyUsed(token) {
  const cache = caches.default;
  const key = new Request("https://takt-it.com/_internal/turnstile-used/" + (await sha256Hex(token)));
  const hit = await cache.match(key);
  if (hit) return true;
  await cache.put(
    key,
    new Response("used", {
      headers: { "Cache-Control": "max-age=300" },
    }),
  );
  return false;
}

async function rateLimited(kind, ip, limit, env) {
  const binding =
    kind === "start" ? env.START_LIMITER : kind === "verify" ? env.START_LIMITER : env.CONFIG_LIMITER;
  if (binding && typeof binding.limit === "function") {
    const outcome = await binding.limit({ key: kind + ":" + ip });
    return !outcome.success;
  }
  const cache = caches.default;
  const bucket = Math.floor(Date.now() / (RATE_WINDOW_SECONDS * 1000));
  const key = new Request(
    "https://takt-it.com/_internal/rate/" + kind + "/" + (await sha256Hex(ip)) + "/" + bucket,
  );
  const hit = await cache.match(key);
  const count = hit ? Number(await hit.text()) || 0 : 0;
  if (count >= limit) return true;
  await cache.put(
    key,
    new Response(String(count + 1), {
      headers: { "Cache-Control": "max-age=" + RATE_WINDOW_SECONDS },
    }),
  );
  return false;
}

function challengeExpired(challengeTs) {
  if (!challengeTs) return true;
  const issued = Date.parse(challengeTs);
  if (Number.isNaN(issued)) return true;
  const age = Date.now() - issued;
  return age > TOKEN_TTL_MS || age < -60_000;
}

async function readToken(request) {
  const contentType = request.headers.get("content-type") || "";
  if (contentType.includes("application/json")) {
    try {
      const body = await request.json();
      return typeof body?.token === "string" ? body.token.trim() : "";
    } catch {
      return "";
    }
  }
  try {
    const form = await request.formData();
    const token = form.get("token") || form.get("cf-turnstile-response");
    return typeof token === "string" ? token.trim() : "";
  } catch {
    return "";
  }
}

async function verifyTurnstile(token, request, env) {
  if (!token) {
    return { ok: false, error: "missing-token", status: 403 };
  }
  if (token.length > 2048) {
    return { ok: false, error: "invalid-token", status: 403 };
  }
  const secret = env.TURNSTILE_SECRET;
  if (!secret) {
    return { ok: false, error: "verification-unavailable", status: 503 };
  }

  const payload = new URLSearchParams();
  payload.set("secret", secret);
  payload.set("response", token);
  const ip = request.headers.get("CF-Connecting-IP");
  if (ip) payload.set("remoteip", ip);

  let outcome;
  try {
    const response = await fetch(SITEVERIFY_URL, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: payload,
    });
    outcome = await response.json();
  } catch {
    return { ok: false, error: "verification-unavailable", status: 503 };
  }

  const codes = Array.isArray(outcome?.["error-codes"]) ? outcome["error-codes"] : [];
  if (!outcome?.success) {
    if (codes.includes("timeout-or-duplicate")) {
      return { ok: false, error: "expired-or-duplicate", status: 403 };
    }
    return { ok: false, error: "verification-failed", status: 403 };
  }
  if (challengeExpired(outcome.challenge_ts)) {
    return { ok: false, error: "expired", status: 403 };
  }
  if (!allowedHostname(outcome.hostname)) {
    return { ok: false, error: "hostname-mismatch", status: 403 };
  }
  if (await tokenAlreadyUsed(token)) {
    return { ok: false, error: "expired-or-duplicate", status: 403 };
  }
  return { ok: true };
}

async function grantFromToken(request, env) {
  const token = await readToken(request);
  const result = await verifyTurnstile(token, request, env);
  if (!result.ok) return result;
  if (!env.TURNSTILE_SECRET) {
    return { ok: false, error: "verification-unavailable", status: 503 };
  }
  const grant = await issueGrantCookie(env);
  return { ok: true, grant };
}

async function handleApi(request, env) {
  const url = new URL(request.url);
  const ip = clientIp(request);

  if (url.pathname === "/api/turnstile/config" && (request.method === "GET" || request.method === "HEAD")) {
    if (await rateLimited("config", ip, CONFIG_RATE_LIMIT, env)) {
      return json({ ok: false, error: "rate-limited" }, 429, { "Retry-After": String(RATE_WINDOW_SECONDS) });
    }
    const sitekey = env.TURNSTILE_SITEKEY || "";
    if (!sitekey) {
      return json({ ok: false, error: "verification-unavailable" }, 503);
    }
    return json(
      {
        ok: true,
        sitekey,
        mode: "managed",
        appearance: "always",
        tokenTtlSeconds: 300,
        grantTtlSeconds: GRANT_TTL_SECONDS,
        idleTtlSeconds: IDLE_TTL_SECONDS,
      },
      200,
    );
  }

  if (url.pathname === "/api/turnstile/session" && (request.method === "GET" || request.method === "HEAD")) {
    if (await rateLimited("config", ip, CONFIG_RATE_LIMIT, env)) {
      return json({ ok: false, error: "rate-limited" }, 429, { "Retry-After": String(RATE_WINDOW_SECONDS) });
    }
    const verified = await grantCookieValid(request, env);
    return json(
      {
        ok: true,
        verified,
        grantTtlSeconds: GRANT_TTL_SECONDS,
        idleTtlSeconds: IDLE_TTL_SECONDS,
      },
      200,
    );
  }

  if (url.pathname === "/api/turnstile/verify" && request.method === "POST") {
    if (await rateLimited("verify", ip, VERIFY_RATE_LIMIT, env)) {
      return json({ ok: false, error: "rate-limited" }, 429, { "Retry-After": String(RATE_WINDOW_SECONDS) });
    }
    const result = await grantFromToken(request, env);
    if (!result.ok) {
      return json({ ok: false, error: result.error }, result.status);
    }
    return json(
      {
        ok: true,
        verified: true,
        grantTtlSeconds: GRANT_TTL_SECONDS,
        idleTtlSeconds: IDLE_TTL_SECONDS,
        expiresAt: result.grant.expiresAt,
      },
      200,
      { "Set-Cookie": result.grant.cookie },
    );
  }

  if (url.pathname === "/api/demo/start" && request.method === "POST") {
    if (await rateLimited("start", ip, START_RATE_LIMIT, env)) {
      return json({ ok: false, error: "rate-limited" }, 429, { "Retry-After": String(RATE_WINDOW_SECONDS) });
    }
    if (await grantCookieValid(request, env)) {
      return json(
        {
          ok: true,
          verified: true,
          grantTtlSeconds: GRANT_TTL_SECONDS,
          idleTtlSeconds: IDLE_TTL_SECONDS,
          expiresAt: Date.now() + GRANT_TTL_SECONDS * 1000,
        },
        200,
      );
    }
    const result = await grantFromToken(request, env);
    if (!result.ok) {
      return json({ ok: false, error: result.error }, result.status);
    }
    return json(
      {
        ok: true,
        verified: true,
        grantTtlSeconds: GRANT_TTL_SECONDS,
        idleTtlSeconds: IDLE_TTL_SECONDS,
        expiresAt: result.grant.expiresAt,
      },
      200,
      { "Set-Cookie": result.grant.cookie },
    );
  }

  if (url.pathname.startsWith("/api/")) {
    return json({ ok: false, error: "not-found" }, 404);
  }

  return env.ASSETS.fetch(request);
}

function isDocumentPath(pathname, request) {
  if (pathname === "/" || pathname.endsWith("/") || pathname.endsWith(".html")) return true;
  const last = pathname.split("/").pop() || "";
  if (!last.includes(".")) return true;
  const accept = request.headers.get("Accept") || "";
  return accept.includes("text/html");
}

function withSiteHeaders(response, extraHeaders) {
  const headers = new Headers(response.headers);
  for (const [name, value] of Object.entries(SECURITY_HEADERS)) {
    headers.set(name, value);
  }
  if (extraHeaders) {
    for (const [name, value] of Object.entries(extraHeaders)) {
      headers.set(name, value);
    }
  }
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

function privateResponse(response) {
  return withSiteHeaders(response, {
    "Cache-Control": "private, no-store",
    Vary: "Cookie",
  });
}

function openAssetResponse(request, response) {
  const url = new URL(request.url);
  const extra = {};
  if (url.pathname === "/taktdock/" || url.pathname === "/privacy/" || url.pathname === AASA_PATH) {
    extra["Cache-Control"] = url.pathname === AASA_PATH ? "public, max-age=3600" : "no-store";
  }
  if (url.pathname === "/taktdock/" || url.pathname === "/privacy/" || url.pathname.endsWith(".html") || url.pathname.endsWith("/")) {
    extra["Content-Type"] = "text/html; charset=utf-8";
  }
  if (url.pathname === AASA_PATH) {
    extra["Content-Type"] = "application/json";
  }
  return withSiteHeaders(response, extra);
}

async function challengeResponse(request, env) {
  const challengeUrl = new URL("/challenge.html", request.url);
  let asset = await env.ASSETS.fetch(
    new Request(challengeUrl, {
      method: "GET",
      headers: request.headers,
    }),
  );
  if (!asset.ok) {
    asset = new Response(FALLBACK_CHALLENGE, {
      status: 200,
      headers: { "Content-Type": "text/html; charset=utf-8" },
    });
  }
  return withSiteHeaders(
    new Response(request.method === "HEAD" ? null : asset.body, {
      status: 200,
      headers: asset.headers,
    }),
    {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      Vary: "Cookie",
    },
  );
}

function lockedAssetResponse() {
  return new Response("Confirm this visit", {
    status: 403,
    headers: {
      "Content-Type": "text/plain; charset=utf-8",
      "Cache-Control": "no-store",
      Vary: "Cookie",
      ...SECURITY_HEADERS,
    },
  });
}

async function serveSite(request, env) {
  const url = new URL(request.url);
  if (url.pathname === AASA_PATH) {
    return openAssetResponse(request, await env.ASSETS.fetch(request));
  }
  if (url.pathname === "/taktdock") {
    return withSiteHeaders(Response.redirect(new URL("/taktdock/", request.url), 308));
  }
  if (url.pathname === "/privacy") {
    return withSiteHeaders(Response.redirect(new URL("/privacy/", request.url), 308));
  }
  if (url.pathname === "/magsafe" || url.pathname === "/magsafe/") {
    return withSiteHeaders(Response.redirect(new URL("/taktdock/", request.url), 308));
  }
  if (OPEN_PATHS.has(url.pathname) && url.pathname !== "/challenge.html") {
    return openAssetResponse(request, await env.ASSETS.fetch(request));
  }
  const verified = await grantCookieValid(request, env);
  if (!verified) {
    if (isDocumentPath(url.pathname, request) || url.pathname === "/challenge.html") {
      return challengeResponse(request, env);
    }
    const asset = await env.ASSETS.fetch(request);
    if (asset.status === 404) {
      return new Response("Not found", {
        status: 404,
        headers: {
          "Content-Type": "text/plain; charset=utf-8",
          "Cache-Control": "no-store",
          ...SECURITY_HEADERS,
        },
      });
    }
    return lockedAssetResponse();
  }
  if (url.pathname === "/challenge.html") {
    return Response.redirect(new URL("/", request.url), 302);
  }
  return privateResponse(await env.ASSETS.fetch(request));
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/_headers" || url.pathname === "/_redirects") {
      return new Response("Not found", {
        status: 404,
        headers: {
          "Content-Type": "text/plain; charset=utf-8",
          "Cache-Control": "no-store",
          ...SECURITY_HEADERS,
        },
      });
    }
    if (url.pathname.startsWith("/api/")) {
      return handleApi(request, env);
    }
    return serveSite(request, env);
  },
};
