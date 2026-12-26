const DESIGN_B64 = "__DESIGN_B64__";

const SITEVERIFY_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify";
const TOKEN_TTL_MS = 300_000;
const SESSION_TTL_SECONDS = 28_800;
const ACCESS_RATE_LIMIT = 8;
const REPORT_RATE_LIMIT = 20;
const RATE_WINDOW_SECONDS = 600;
const COOKIE_NAME = "evt0_access";
const GATE_VERSION = 2;
const ALLOWED_HOSTNAMES = new Set(["takt-magsafe-listener-evt0.pages.dev"]);

const NAME_RE = /^[\p{L}][\p{L}'’.\- ]{0,58}[\p{L}.]$/u;
const PLACEHOLDER_PARTS = new Set([
  "aa", "aaa", "abc", "abcd", "admin", "anonymous", "asdf", "bar", "demo",
  "dummy", "example", "fake", "firstname", "foo", "guest", "lastname", "legal",
  "mouse", "name", "none", "null", "placeholder", "qwerty", "sample", "test",
  "tester", "testing", "unknown", "user", "username", "visitor", "xxx", "xyz",
]);
const PLACEHOLDER_FULL = new Set([
  "john doe", "jane doe", "john smith", "jane smith", "first last",
  "legal name", "full name", "your name", "test user", "test tester",
  "gate tester", "mickey mouse", "donald duck", "foo bar", "asdf asdf",
  "abc def", "aaa aaa", "n a", "na na",
]);

const SECURITY_HEADERS = {
  "Strict-Transport-Security": "max-age=31536000; includeSubDomains; preload",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
  "Referrer-Policy": "no-referrer",
  "X-Robots-Tag": "noindex, nofollow",
  "Permissions-Policy": "accelerometer=(), camera=(), geolocation=(), gyroscope=(), magnetometer=(), microphone=(), payment=(), usb=()",
  "Cross-Origin-Opener-Policy": "same-origin",
  "Content-Security-Policy": [
    "default-src 'none'",
    "script-src https://challenges.cloudflare.com",
    "frame-src https://challenges.cloudflare.com",
    "style-src 'unsafe-inline' https://challenges.cloudflare.com",
    "img-src data: https://challenges.cloudflare.com",
    "connect-src 'self' https://challenges.cloudflare.com",
    "form-action 'self'",
    "base-uri 'none'",
    "frame-ancestors 'none'",
    "upgrade-insecure-requests",
  ].join("; "),
};

function html(body, status = 200, extra = {}) {
  return new Response(body, {
    status,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      ...SECURITY_HEADERS,
      ...extra,
    },
  });
}

function text(body, status = 200, extra = {}) {
  return new Response(body, {
    status,
    headers: {
      "content-type": "text/plain; charset=utf-8",
      "cache-control": "no-store",
      ...SECURITY_HEADERS,
      ...extra,
    },
  });
}

function escapeHtml(value) {
  return String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function normalizeName(value) {
  return String(value || "").trim().replace(/\s+/g, " ");
}

function letterCount(value) {
  return (String(value).match(/\p{L}/gu) || []).length;
}

function validNamePart(value) {
  if (!NAME_RE.test(value) || letterCount(value) < 2) return false;
  if (/\d/.test(value)) return false;
  const compact = value.toLowerCase().replace(/[^\p{L}]+/gu, "");
  if (PLACEHOLDER_PARTS.has(compact)) return false;
  if (/^(.)\1+$/u.test(compact)) return false;
  return true;
}

function validLegalName(first, last) {
  if (!validNamePart(first) || !validNamePart(last)) return false;
  const full = `${first} ${last}`.toLowerCase();
  if (PLACEHOLDER_FULL.has(full)) return false;
  if (first.toLowerCase() === last.toLowerCase() && PLACEHOLDER_PARTS.has(first.toLowerCase())) return false;
  return true;
}

function b64url(bytes) {
  let textValue = "";
  for (const byte of bytes) textValue += String.fromCharCode(byte);
  return btoa(textValue).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

function b64urlDecode(value) {
  const padded = value.replaceAll("-", "+").replaceAll("_", "/") + "===".slice((value.length + 3) % 4);
  const decoded = atob(padded);
  return Uint8Array.from(decoded, (char) => char.charCodeAt(0));
}

function timingSafeEqualBytes(left, right) {
  if (!(left instanceof Uint8Array) || !(right instanceof Uint8Array)) return false;
  if (left.byteLength !== right.byteLength) return false;
  if (crypto.subtle && typeof crypto.subtle.timingSafeEqual === "function") {
    return crypto.subtle.timingSafeEqual(left, right);
  }
  let diff = 0;
  for (let i = 0; i < left.byteLength; i += 1) diff |= left[i] ^ right[i];
  return diff === 0;
}

function timingSafeEqualText(left, right) {
  const encoder = new TextEncoder();
  const a = encoder.encode(String(left));
  const b = encoder.encode(String(right));
  if (a.byteLength !== b.byteLength) {
    const dummy = encoder.encode(String(left) + "x");
    timingSafeEqualBytes(dummy, dummy);
    return false;
  }
  return timingSafeEqualBytes(a, b);
}

async function hmacBytes(secret, value) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value));
  return new Uint8Array(signature);
}

async function hmac(secret, value) {
  return b64url(await hmacBytes(secret, value));
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function signAccess(secret, record) {
  const payload = b64url(new TextEncoder().encode(JSON.stringify(record)));
  return payload + "." + (await hmac(secret, payload));
}

async function readAccess(secret, cookieHeader) {
  const match = new RegExp("(?:^|;\\s*)" + COOKIE_NAME + "=([^;]+)").exec(cookieHeader || "");
  if (!match) return null;
  const token = match[1];
  const dot = token.lastIndexOf(".");
  if (dot <= 0) return null;
  const payload = token.slice(0, dot);
  const signature = token.slice(dot + 1);
  if (!payload || !signature) return null;
  let given;
  try {
    given = b64urlDecode(signature);
  } catch {
    return null;
  }
  const expected = await hmacBytes(secret, payload);
  if (!timingSafeEqualBytes(expected, given)) return null;
  try {
    const record = JSON.parse(new TextDecoder().decode(b64urlDecode(payload)));
    if (!record || record.v !== GATE_VERSION) return null;
    if (!validLegalName(record.first, record.last) || !record.id) return null;
    if (!record.exp || Date.now() > Number(record.exp)) return null;
    return record;
  } catch {
    return null;
  }
}

function clientIp(request) {
  return request.headers.get("CF-Connecting-IP") || "unknown";
}

function envReady(env) {
  return Boolean(
    env &&
    env.ACCESS &&
    env.ACCESS_SECRET &&
    env.REPORT_KEY &&
    env.TURNSTILE_SECRET &&
    env.TURNSTILE_SITEKEY,
  );
}

function allowedHostname(hostname) {
  const host = String(hostname || "").toLowerCase();
  if (ALLOWED_HOSTNAMES.has(host)) return true;
  return host.endsWith(".takt-magsafe-listener-evt0.pages.dev");
}

function challengeExpired(challengeTs) {
  if (!challengeTs) return true;
  const issued = Date.parse(challengeTs);
  if (Number.isNaN(issued)) return true;
  const age = Date.now() - issued;
  return age > TOKEN_TTL_MS || age < -60_000;
}

async function rateLimited(env, kind, ip, limit) {
  const bucket = Math.floor(Date.now() / (RATE_WINDOW_SECONDS * 1000));
  const key = `rate:${kind}:${await sha256Hex(ip)}:${bucket}`;
  const current = Number(await env.ACCESS.get(key)) || 0;
  if (current >= limit) return true;
  await env.ACCESS.put(key, String(current + 1), { expirationTtl: RATE_WINDOW_SECONDS + 60 });
  return false;
}

async function tokenAlreadyUsed(env, token) {
  const key = "tok:" + (await sha256Hex(token));
  const hit = await env.ACCESS.get(key);
  return Boolean(hit);
}

async function markTokenUsed(env, token) {
  const key = "tok:" + (await sha256Hex(token));
  await env.ACCESS.put(key, "used", { expirationTtl: 300 });
}

async function verifyTurnstile(token, request, env) {
  if (!token) return { ok: false, error: "Complete the Cloudflare Turnstile check before access.", status: 403 };
  if (token.length > 2048) return { ok: false, error: "The Turnstile check was not valid.", status: 403 };
  if (await tokenAlreadyUsed(env, token)) {
    return { ok: false, error: "That Turnstile check was already used. Complete it again.", status: 403 };
  }

  const payload = new URLSearchParams();
  payload.set("secret", env.TURNSTILE_SECRET);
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
    if (!response.ok) {
      return { ok: false, error: "Access stayed closed because Turnstile could not be verified.", status: 503 };
    }
    outcome = await response.json();
  } catch {
    return { ok: false, error: "Access stayed closed because Turnstile could not be verified.", status: 503 };
  }

  const codes = Array.isArray(outcome?.["error-codes"]) ? outcome["error-codes"] : [];
  if (!outcome?.success) {
    if (codes.includes("timeout-or-duplicate")) {
      return { ok: false, error: "That Turnstile check expired or was already used. Complete it again.", status: 403 };
    }
    return { ok: false, error: "The Turnstile check must be green before access.", status: 403 };
  }
  if (challengeExpired(outcome.challenge_ts)) {
    return { ok: false, error: "That Turnstile check expired. Complete it again.", status: 403 };
  }
  if (!allowedHostname(outcome.hostname)) {
    return { ok: false, error: "The Turnstile check must be green before access.", status: 403 };
  }
  return { ok: true };
}

function gatePage(sitekey, error = "") {
  const widget = sitekey
    ? `<div class="cf-turnstile" data-sitekey="${escapeHtml(sitekey)}" data-theme="light"></div>
      <script src="https://challenges.cloudflare.com/turnstile/v0/api.js" async defer></script>`
    : `<p class="error">Access is closed because the Turnstile check is not configured.</p>`;
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <meta name="robots" content="noindex, nofollow" />
  <title>Access — Takt MagSafe Listener EVT-0</title>
  <style>
    :root { color-scheme: light; }
    body { margin: 0; font: 16px/1.45 Inter, "Helvetica Neue", Helvetica, Arial, sans-serif; color: #1d1d1f; background: #f5f5f7; }
    main { max-width: 680px; margin: 0 auto; padding: 48px 24px 72px; }
    h1 { font-size: 32px; letter-spacing: -0.03em; margin: 0 0 8px; }
    .note { color: #6e6e73; }
    .card { background: #fff; padding: 20px 20px 8px; margin-top: 20px; }
    label { display: block; font-weight: 600; margin: 14px 0 6px; }
    input[type="text"] { width: 100%; box-sizing: border-box; font: inherit; padding: 10px 12px; border: 1px solid #d2d2d7; }
    .check { display: flex; gap: 10px; align-items: flex-start; margin: 16px 0; font-weight: 400; }
    button { font: inherit; background: #1d1d1f; color: #fff; border: 0; padding: 12px 16px; margin: 8px 0 16px; }
    .error { color: #b00020; }
    ol { padding-left: 20px; }
    .cf-turnstile { margin: 16px 0 8px; }
  </style>
</head>
<body>
  <main>
    <p class="note">EVT-0 · confidential factory design</p>
    <h1>Access requires your legal name</h1>
    <p>This page is a confidential Takt MagSafe Listener EVT-0 design. It is not a public product page, not a licence, and not permission to manufacture, copy, or share the design.</p>
    <div class="card">
      <p><strong>Strict disclaimer.</strong> Before you see the design, you must complete the Cloudflare Turnstile check, enter your full legal first name and last name, and accept this disclaimer. That name, your IP address, and the time of access are recorded and reported to the owner of this page. Access is refused if Turnstile is not green, the name is incomplete, the disclaimer is not accepted, or the report cannot be saved.</p>
      <ol>
        <li>Complete the Turnstile check. Access stays closed until that check is green and verified on the server.</li>
        <li>Use your full legal first name and last name. Initials, nicknames, a single name, and placeholder names are refused.</li>
        <li>The design, drawings, and renders stay confidential. Do not copy, forward, publish, or quote from them except to prepare the EVT-0 factory response you were asked for.</li>
        <li>Viewing this page does not grant a MagSafe, Apple, or Takt trademark licence, and it does not create a partnership.</li>
        <li>The accessory is unbuilt. Nothing on the page is a measured performance claim.</li>
        <li>If you do not accept these terms, leave this page.</li>
      </ol>
      ${error ? `<p class="error">${escapeHtml(error)}</p>` : ""}
      <form method="post" action="/access">
        <label for="first">Legal first name</label>
        <input id="first" name="first" type="text" autocomplete="given-name" required />
        <label for="last">Legal last name</label>
        <input id="last" name="last" type="text" autocomplete="family-name" required />
        ${widget}
        <label class="check"><input name="legal" type="checkbox" value="yes" required /> I confirm these are my full legal first and last names, and I understand the name will be reported to the owner before I see the design.</label>
        <label class="check"><input name="accept" type="checkbox" value="yes" required /> I have read and accept this disclaimer.</label>
        <button type="submit">Record my name and continue</button>
      </form>
    </div>
  </main>
</body>
</html>`;
}

function closedPage(sitekey, message, status = 503) {
  return html(gatePage(sitekey, message), status);
}

function designPage(record) {
  const design = new TextDecoder().decode(Uint8Array.from(atob(DESIGN_B64), (char) => char.charCodeAt(0)));
  const banner = `<p class="note">Access recorded for ${escapeHtml(record.first)} ${escapeHtml(record.last)}. This confidential design was released only after Turnstile succeeded and that legal name was reported to the owner.</p>`;
  return design.replace("<body>", "<body>\n  " + banner);
}

async function listReports(env) {
  const rows = [];
  let cursor;
  do {
    const listed = await env.ACCESS.list({ prefix: "access:", cursor });
    for (const key of listed.keys) {
      const value = await env.ACCESS.get(key.name, "json");
      if (value) rows.push(value);
    }
    cursor = listed.list_complete ? undefined : listed.cursor;
  } while (cursor);
  rows.sort((a, b) => String(b.at).localeCompare(String(a.at)));
  return rows;
}

function reportsPage(rows) {
  const items = rows.length
    ? rows.map((row) => `<tr><td>${escapeHtml(row.at)}</td><td>${escapeHtml(row.first)} ${escapeHtml(row.last)}</td><td>${escapeHtml(row.ip || "")}</td><td>${escapeHtml(row.turnstile || "")}</td></tr>`).join("")
    : `<tr><td colspan="4">No names have been recorded yet.</td></tr>`;
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="robots" content="noindex, nofollow" />
  <title>EVT-0 access report</title>
  <style>
    body { margin: 0; font: 16px/1.45 Inter, "Helvetica Neue", Helvetica, Arial, sans-serif; color: #1d1d1f; background: #f5f5f7; }
    main { max-width: 960px; margin: 0 auto; padding: 40px 24px; }
    table { width: 100%; border-collapse: collapse; background: #fff; }
    th, td { text-align: left; padding: 10px 12px; border-bottom: 1px solid #d2d2d7; }
  </style>
</head>
<body>
  <main>
    <h1>EVT-0 access report</h1>
    <p>Each row is a full legal name recorded before the design was shown. Turnstile, IP, and timestamp are stored with the name.</p>
    <table>
      <thead><tr><th>Recorded at (UTC)</th><th>Legal name</th><th>IP</th><th>Turnstile</th></tr></thead>
      <tbody>${items}</tbody>
    </table>
  </main>
</body>
</html>`;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const sitekey = env && env.TURNSTILE_SITEKEY ? env.TURNSTILE_SITEKEY : "";

    if (url.pathname === "/robots.txt" && request.method === "GET") {
      return text("User-agent: *\nDisallow: /\n");
    }

    if (!envReady(env)) {
      return closedPage(sitekey, "Access is closed because the name report or Turnstile check could not be prepared.");
    }

    try {
      if (url.pathname === "/owner/reports") {
        if (await rateLimited(env, "report", clientIp(request), REPORT_RATE_LIMIT)) {
          return closedPage(sitekey, "Too many report requests. Try again later.", 429);
        }
        const key = url.searchParams.get("key") || "";
        if (!timingSafeEqualText(key, env.REPORT_KEY)) {
          return closedPage(sitekey, "That report link is not valid.", 403);
        }
        return html(reportsPage(await listReports(env)));
      }

      if (request.method === "POST" && url.pathname === "/access") {
        if (await rateLimited(env, "access", clientIp(request), ACCESS_RATE_LIMIT)) {
          return closedPage(sitekey, "Too many access attempts. Try again later.", 429);
        }
        const form = await request.formData();
        const token = String(form.get("cf-turnstile-response") || form.get("token") || "").trim();
        const turnstile = await verifyTurnstile(token, request, env);
        if (!turnstile.ok) return closedPage(sitekey, turnstile.error, turnstile.status);

        const first = normalizeName(form.get("first"));
        const last = normalizeName(form.get("last"));
        if (!validLegalName(first, last)) {
          return closedPage(sitekey, "Enter your full legal first name and last name. A single name, initials, a nickname, or a placeholder is not enough.", 400);
        }
        if (form.get("legal") !== "yes" || form.get("accept") !== "yes") {
          return closedPage(sitekey, "Confirm your full legal name and accept the disclaimer before access.", 400);
        }

        const record = {
          id: crypto.randomUUID(),
          first,
          last,
          at: new Date().toISOString(),
          ip: clientIp(request),
          turnstile: "verified",
          host: url.hostname,
        };
        try {
          await env.ACCESS.put("access:" + record.at + ":" + record.id, JSON.stringify(record));
          await env.ACCESS.put("id:" + record.id, JSON.stringify({ at: record.at, first, last }));
          await markTokenUsed(env, token);
        } catch {
          return closedPage(sitekey, "Access stayed closed because the name could not be reported.");
        }

        const cookie = await signAccess(env.ACCESS_SECRET, {
          v: GATE_VERSION,
          id: record.id,
          first,
          last,
          exp: Date.now() + SESSION_TTL_SECONDS * 1000,
        });
        return new Response(null, {
          status: 303,
          headers: {
            location: "/",
            "set-cookie": `${COOKIE_NAME}=${cookie}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=${SESSION_TTL_SECONDS}`,
            "cache-control": "no-store",
            ...SECURITY_HEADERS,
          },
        });
      }

      const access = await readAccess(env.ACCESS_SECRET, request.headers.get("cookie"));
      if (!access) return html(gatePage(sitekey));
      const indexed = await env.ACCESS.get("id:" + access.id);
      if (!indexed) return html(gatePage(sitekey, "Access stayed closed because the reported name could not be confirmed."));
      return html(designPage(access));
    } catch {
      return closedPage(sitekey, "Access stayed closed because the gate could not confirm a recorded name.");
    }
  },
};
