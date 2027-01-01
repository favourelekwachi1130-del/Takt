const SESSION_TTL_SECONDS = 60 * 60 * 24 * 30;
const APPLE_ISSUER = "https://appleid.apple.com";
const APPLE_JWKS_URL = "https://appleid.apple.com/auth/keys";
const MAX_JSON_BYTES = 1_500_000;
const MAX_AUDIO_BYTES = 200 * 1024 * 1024;
const RATE_WINDOW_SECONDS = 60;
const AUTH_RATE_LIMIT = 20;
const API_RATE_LIMIT = 120;
const ALLOWED_AUDIO_TYPES = new Set([
  "audio/x-caf",
  "audio/wav",
  "audio/wave",
  "audio/x-wav",
  "audio/mp4",
  "audio/aac",
  "application/octet-stream",
]);

const SECURITY_HEADERS = {
  "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
  "Referrer-Policy": "no-referrer",
  "Cache-Control": "no-store",
  "Cross-Origin-Resource-Policy": "same-site",
};

let jwksCache = { keys: null, fetchedAt: 0 };

function json(body, status, extraHeaders) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...SECURITY_HEADERS,
      ...(extraHeaders || {}),
    },
  });
}

function clientIp(request) {
  return request.headers.get("CF-Connecting-IP") || "unknown";
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

function bytesToBase64Url(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function base64UrlToBytes(value) {
  const padded = value.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((value.length + 3) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

function timingSafeEqual(left, right) {
  if (left.length !== right.length) return false;
  let mismatch = 0;
  for (let i = 0; i < left.length; i += 1) mismatch |= left.charCodeAt(i) ^ right.charCodeAt(i);
  return mismatch === 0;
}

async function hmacSign(secret, value) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value));
  return bytesToBase64Url(new Uint8Array(signature));
}

async function issueSession(env, userId) {
  const secret = env.SESSION_SECRET;
  if (!secret) return null;
  const header = bytesToBase64Url(new TextEncoder().encode(JSON.stringify({ alg: "HS256", typ: "JWT" })));
  const now = Math.floor(Date.now() / 1000);
  const payload = bytesToBase64Url(
    new TextEncoder().encode(
      JSON.stringify({
        sub: userId,
        iss: "takt-api",
        iat: now,
        exp: now + SESSION_TTL_SECONDS,
      }),
    ),
  );
  const signature = await hmacSign(secret, header + "." + payload);
  return {
    token: header + "." + payload + "." + signature,
    expiresAt: (now + SESSION_TTL_SECONDS) * 1000,
  };
}

async function readSession(request, env) {
  const secret = env.SESSION_SECRET;
  if (!secret) return { error: "auth-unavailable", status: 503 };
  const header = request.headers.get("Authorization") || "";
  const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
  if (!token) return { error: "unauthorized", status: 401 };
  const parts = token.split(".");
  if (parts.length !== 3) return { error: "unauthorized", status: 401 };
  const expected = await hmacSign(secret, parts[0] + "." + parts[1]);
  if (!timingSafeEqual(expected, parts[2])) return { error: "unauthorized", status: 401 };
  let payload;
  try {
    payload = JSON.parse(new TextDecoder().decode(base64UrlToBytes(parts[1])));
  } catch {
    return { error: "unauthorized", status: 401 };
  }
  if (!payload?.sub || payload.iss !== "takt-api") return { error: "unauthorized", status: 401 };
  if (!Number.isFinite(payload.exp) || payload.exp <= Math.floor(Date.now() / 1000)) {
    return { error: "expired", status: 401 };
  }
  return { userId: String(payload.sub) };
}

async function rateLimited(kind, ip, limit, env) {
  const binding = kind === "auth" ? env.AUTH_LIMITER : env.API_LIMITER;
  if (binding && typeof binding.limit === "function") {
    const outcome = await binding.limit({ key: kind + ":" + ip });
    return !outcome.success;
  }
  const cache = caches.default;
  const bucket = Math.floor(Date.now() / (RATE_WINDOW_SECONDS * 1000));
  const key = new Request(
    "https://api.takt-it.com/_internal/rate/" + kind + "/" + (await sha256Hex(ip)) + "/" + bucket,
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

function allowedAppleAudiences(env) {
  return String(env.APPLE_CLIENT_ID || "com.presentationtimer.PresentationTimer")
    .split(",")
    .map((value) => value.trim())
    .filter(Boolean);
}

async function loadAppleJwks(env) {
  if (env.APPLE_JWKS && typeof env.APPLE_JWKS === "object") return env.APPLE_JWKS;
  const now = Date.now();
  if (jwksCache.keys && now - jwksCache.fetchedAt < 60 * 60 * 1000) return jwksCache.keys;
  const response = await fetch(APPLE_JWKS_URL);
  if (!response.ok) throw new Error("jwks-unavailable");
  const body = await response.json();
  jwksCache = { keys: body, fetchedAt: now };
  return body;
}

async function verifyAppleIdentityToken(identityToken, nonce, env) {
  const parts = String(identityToken || "").split(".");
  if (parts.length !== 3) return { ok: false, error: "invalid-identity-token" };
  let header;
  let payload;
  try {
    header = JSON.parse(new TextDecoder().decode(base64UrlToBytes(parts[0])));
    payload = JSON.parse(new TextDecoder().decode(base64UrlToBytes(parts[1])));
  } catch {
    return { ok: false, error: "invalid-identity-token" };
  }
  if (header.alg !== "RS256" || !header.kid) return { ok: false, error: "invalid-identity-token" };

  let jwks;
  try {
    jwks = await loadAppleJwks(env);
  } catch {
    return { ok: false, error: "apple-keys-unavailable", status: 503 };
  }
  const jwk = (jwks.keys || []).find((key) => key.kid === header.kid && key.kty === "RSA");
  if (!jwk) return { ok: false, error: "unknown-apple-key" };

  const cryptoKey = await crypto.subtle.importKey(
    "jwk",
    jwk,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const valid = await crypto.subtle.verify(
    "RSASSA-PKCS1-v1_5",
    cryptoKey,
    base64UrlToBytes(parts[2]),
    new TextEncoder().encode(parts[0] + "." + parts[1]),
  );
  if (!valid) return { ok: false, error: "invalid-identity-token" };
  if (payload.iss !== APPLE_ISSUER) return { ok: false, error: "invalid-issuer" };
  const audiences = allowedAppleAudiences(env);
  const audience = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
  if (!audience.some((value) => audiences.includes(value))) {
    return { ok: false, error: "invalid-audience" };
  }
  const now = Math.floor(Date.now() / 1000);
  if (!Number.isFinite(payload.exp) || payload.exp <= now) return { ok: false, error: "expired-identity-token" };
  if (!payload.sub) return { ok: false, error: "invalid-identity-token" };
  if (nonce) {
    const hashed = await sha256Hex(nonce);
    if (!payload.nonce || (payload.nonce !== nonce && payload.nonce !== hashed)) {
      return { ok: false, error: "nonce-mismatch" };
    }
  }
  return { ok: true, appleSub: String(payload.sub) };
}

async function readJson(request) {
  const length = Number(request.headers.get("Content-Length") || "0");
  if (length > MAX_JSON_BYTES) return { error: "payload-too-large", status: 413 };
  try {
    const body = await request.json();
    if (!body || typeof body !== "object") return { error: "invalid-json", status: 400 };
    return { body };
  } catch {
    return { error: "invalid-json", status: 400 };
  }
}

function nowIso() {
  return new Date().toISOString();
}

function asText(value, fallback = "") {
  return typeof value === "string" ? value : fallback;
}

function asOptionalText(value) {
  return typeof value === "string" && value ? value : null;
}

async function getUser(env, userId) {
  return env.MEETINGS.prepare("SELECT * FROM users WHERE id = ?").bind(userId).first();
}

async function requireUser(request, env) {
  const session = await readSession(request, env);
  if (session.error) return session;
  if (!env.MEETINGS) return { error: "meeting-store-unavailable", status: 503 };
  const user = await getUser(env, session.userId);
  if (!user) return { error: "unauthorized", status: 401 };
  return { user };
}

function requireCloudSync(user) {
  if (!user.cloud_sync_enabled) return { error: "cloud-sync-off", status: 403 };
  return null;
}

async function upsertUser(env, appleSub) {
  const existing = await env.MEETINGS.prepare("SELECT * FROM users WHERE apple_sub = ?").bind(appleSub).first();
  if (existing) return existing;
  const user = {
    id: crypto.randomUUID(),
    apple_sub: appleSub,
    created_at: nowIso(),
    cloud_sync_enabled: 0,
    cloud_sync_enabled_at: null,
  };
  await env.MEETINGS.prepare(
    "INSERT INTO users (id, apple_sub, created_at, cloud_sync_enabled, cloud_sync_enabled_at) VALUES (?, ?, ?, 0, NULL)",
  )
    .bind(user.id, user.apple_sub, user.created_at)
    .run();
  return user;
}

function meetingFromRow(row, speakers, lines, notes) {
  return {
    id: row.id,
    title: row.title,
    startedAt: row.started_at,
    endedAt: row.ended_at,
    source: row.source,
    consentGrantedAt: row.consent_granted_at,
    speakerSense: row.speaker_sense,
    interpretation: row.interpretation_json ? JSON.parse(row.interpretation_json) : null,
    soundEvents: row.sound_events_json ? JSON.parse(row.sound_events_json) : null,
    audio: row.audio_object_key
      ? {
          objectKey: row.audio_object_key,
          contentType: row.audio_content_type,
          bytes: row.audio_bytes,
        }
      : null,
    updatedAt: row.updated_at,
    speakers,
    lines,
    recapNotes: notes,
  };
}

async function loadMeeting(env, ownerId, meetingId) {
  const row = await env.MEETINGS.prepare(
    "SELECT * FROM meetings WHERE id = ? AND owner_id = ? AND deleted_at IS NULL",
  )
    .bind(meetingId, ownerId)
    .first();
  if (!row) return null;
  const speakers = (
    await env.MEETINGS.prepare(
      "SELECT speaker_index AS speakerIndex, display_name AS displayName FROM speakers WHERE meeting_id = ? AND owner_id = ? ORDER BY speaker_index",
    )
      .bind(meetingId, ownerId)
      .all()
  ).results;
  const lines = (
    await env.MEETINGS.prepare(
      `SELECT id, spoken_at AS spokenAt, spoken_until AS spokenUntil, text, is_final AS isFinal,
              language, speaker_index AS speakerIndex, speaker_label AS speakerLabel,
              turn_index AS turnIndex, overlap
         FROM transcript_lines
        WHERE meeting_id = ? AND owner_id = ?
        ORDER BY sort_index`,
    )
      .bind(meetingId, ownerId)
      .all()
  ).results.map((line) => ({
    ...line,
    isFinal: Boolean(line.isFinal),
    overlap: Boolean(line.overlap),
  }));
  const recapNotes = (
    await env.MEETINGS.prepare(
      `SELECT id, kind, body, source_id AS sourceID, source_label AS sourceLabel, created_at AS createdAt
         FROM recap_notes
        WHERE meeting_id = ? AND owner_id = ?
        ORDER BY created_at`,
    )
      .bind(meetingId, ownerId)
      .all()
  ).results;
  return meetingFromRow(row, speakers, lines, recapNotes);
}

function recapNotesFromMeeting(meeting) {
  const notes = [];
  const interpretation = meeting.interpretation || {};
  const createdAt = interpretation.generatedAt || nowIso();
  if (interpretation.summary) {
    notes.push({
      id: meeting.id + ":summary",
      kind: "summary",
      body: String(interpretation.summary),
      sourceID: null,
      sourceLabel: null,
      createdAt,
    });
  }
  for (const [kind, items] of [
    ["decision", interpretation.decisions],
    ["action", interpretation.actions],
    ["question", interpretation.openQuestions],
    ["remembered", interpretation.remembered],
  ]) {
    if (!Array.isArray(items)) continue;
    for (const item of items) {
      if (!item || typeof item !== "object") continue;
      notes.push({
        id: asText(item.id, crypto.randomUUID()),
        kind,
        body: asText(item.text),
        sourceID: asOptionalText(item.sourceID),
        sourceLabel: asOptionalText(item.sourceLabel),
        createdAt,
      });
    }
  }
  if (Array.isArray(meeting.recapNotes)) {
    for (const item of meeting.recapNotes) {
      if (!item || typeof item !== "object" || !item.body) continue;
      notes.push({
        id: asText(item.id, crypto.randomUUID()),
        kind: asText(item.kind, "note"),
        body: asText(item.body),
        sourceID: asOptionalText(item.sourceID),
        sourceLabel: asOptionalText(item.sourceLabel),
        createdAt: asText(item.createdAt, createdAt),
      });
    }
  }
  return notes;
}

function speakersFromMeeting(meeting) {
  const names = new Map();
  if (Array.isArray(meeting.speakers)) {
    for (const speaker of meeting.speakers) {
      if (!speaker || !Number.isInteger(speaker.speakerIndex)) continue;
      names.set(speaker.speakerIndex, asOptionalText(speaker.displayName));
    }
  }
  if (Array.isArray(meeting.lines)) {
    for (const line of meeting.lines) {
      if (!line || !Number.isInteger(line.speakerIndex)) continue;
      if (!names.has(line.speakerIndex)) names.set(line.speakerIndex, asOptionalText(line.speakerLabel));
      else if (!names.get(line.speakerIndex) && line.speakerLabel) names.set(line.speakerIndex, line.speakerLabel);
    }
  }
  return [...names.entries()].map(([speakerIndex, displayName]) => ({ speakerIndex, displayName }));
}

async function saveMeeting(env, ownerId, meetingId, meeting) {
  const existing = await env.MEETINGS.prepare("SELECT owner_id, audio_object_key, audio_content_type, audio_bytes FROM meetings WHERE id = ?")
    .bind(meetingId)
    .first();
  if (existing && existing.owner_id !== ownerId) return { error: "not-found", status: 404 };

  const title = asText(meeting.title, "Meeting").slice(0, 200);
  const startedAt = asText(meeting.startedAt, nowIso());
  const updatedAt = nowIso();
  const statements = [
    env.MEETINGS.prepare(
      `INSERT INTO meetings (
          id, owner_id, title, started_at, ended_at, source, consent_granted_at, speaker_sense,
          interpretation_json, sound_events_json, audio_object_key, audio_content_type, audio_bytes,
          updated_at, deleted_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
        ON CONFLICT(id) DO UPDATE SET
          title = excluded.title,
          started_at = excluded.started_at,
          ended_at = excluded.ended_at,
          source = excluded.source,
          consent_granted_at = excluded.consent_granted_at,
          speaker_sense = excluded.speaker_sense,
          interpretation_json = excluded.interpretation_json,
          sound_events_json = excluded.sound_events_json,
          updated_at = excluded.updated_at,
          deleted_at = NULL
        WHERE meetings.owner_id = excluded.owner_id`,
    ).bind(
      meetingId,
      ownerId,
      title,
      startedAt,
      asOptionalText(meeting.endedAt),
      asOptionalText(meeting.source),
      asOptionalText(meeting.consentGrantedAt),
      asOptionalText(meeting.speakerSense),
      meeting.interpretation ? JSON.stringify(meeting.interpretation) : null,
      meeting.soundEvents ? JSON.stringify(meeting.soundEvents) : null,
      existing?.audio_object_key || null,
      existing?.audio_content_type || null,
      existing?.audio_bytes || null,
      updatedAt,
    ),
    env.MEETINGS.prepare("DELETE FROM speakers WHERE meeting_id = ? AND owner_id = ?").bind(meetingId, ownerId),
    env.MEETINGS.prepare("DELETE FROM transcript_lines WHERE meeting_id = ? AND owner_id = ?").bind(meetingId, ownerId),
    env.MEETINGS.prepare("DELETE FROM recap_notes WHERE meeting_id = ? AND owner_id = ?").bind(meetingId, ownerId),
  ];

  for (const speaker of speakersFromMeeting(meeting)) {
    statements.push(
      env.MEETINGS.prepare(
        "INSERT INTO speakers (meeting_id, owner_id, speaker_index, display_name) VALUES (?, ?, ?, ?)",
      ).bind(meetingId, ownerId, speaker.speakerIndex, speaker.displayName),
    );
  }

  const lines = Array.isArray(meeting.lines) ? meeting.lines : [];
  lines.forEach((line, index) => {
    if (!line || typeof line !== "object") return;
    statements.push(
      env.MEETINGS.prepare(
        `INSERT INTO transcript_lines (
            id, meeting_id, owner_id, spoken_at, spoken_until, text, is_final, language,
            speaker_index, speaker_label, turn_index, overlap, sort_index
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      ).bind(
        asText(line.id, crypto.randomUUID()),
        meetingId,
        ownerId,
        asOptionalText(line.spokenAt),
        asOptionalText(line.spokenUntil),
        asText(line.text),
        line.isFinal === false ? 0 : 1,
        asOptionalText(line.language),
        Number.isInteger(line.speakerIndex) ? line.speakerIndex : null,
        asOptionalText(line.speakerLabel),
        Number.isInteger(line.turnIndex) ? line.turnIndex : 0,
        line.overlap ? 1 : 0,
        index,
      ),
    );
  });

  for (const note of recapNotesFromMeeting({ ...meeting, id: meetingId })) {
    if (!note.body) continue;
    statements.push(
      env.MEETINGS.prepare(
        `INSERT INTO recap_notes (id, meeting_id, owner_id, kind, body, source_id, source_label, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      ).bind(note.id, meetingId, ownerId, note.kind, note.body, note.sourceID, note.sourceLabel, note.createdAt),
    );
  }

  await env.MEETINGS.batch(statements);
  return { meeting: await loadMeeting(env, ownerId, meetingId) };
}

function audioStoreReady(env) {
  return Boolean(env.AUDIO && typeof env.AUDIO.put === "function");
}

function audioObjectKey(ownerId, meetingId) {
  return ownerId + "/" + meetingId + "/audio";
}

async function handleAuthApple(request, env) {
  if (!env.MEETINGS) return json({ ok: false, error: "meeting-store-unavailable" }, 503);
  if (!env.SESSION_SECRET) return json({ ok: false, error: "auth-unavailable" }, 503);
  const parsed = await readJson(request);
  if (parsed.error) return json({ ok: false, error: parsed.error }, parsed.status);
  const identityToken = asText(parsed.body.identityToken).trim();
  const nonce = asText(parsed.body.nonce).trim();
  if (!identityToken) return json({ ok: false, error: "missing-identity-token" }, 400);
  const verified = await verifyAppleIdentityToken(identityToken, nonce, env);
  if (!verified.ok) return json({ ok: false, error: verified.error }, verified.status || 401);
  const user = await upsertUser(env, verified.appleSub);
  const session = await issueSession(env, user.id);
  return json({
    ok: true,
    token: session.token,
    expiresAt: session.expiresAt,
    user: {
      id: user.id,
      cloudSyncEnabled: Boolean(user.cloud_sync_enabled),
    },
  });
}

async function handleAccount(request, env, user) {
  if (request.method === "GET") {
    return json({
      ok: true,
      user: { id: user.id, cloudSyncEnabled: Boolean(user.cloud_sync_enabled) },
    });
  }
  if (request.method === "PUT") {
    const parsed = await readJson(request);
    if (parsed.error) return json({ ok: false, error: parsed.error }, parsed.status);
    if (typeof parsed.body.cloudSyncEnabled !== "boolean") {
      return json({ ok: false, error: "invalid-sync-flag" }, 400);
    }
    const enabled = parsed.body.cloudSyncEnabled ? 1 : 0;
    const enabledAt = enabled ? nowIso() : null;
    await env.MEETINGS.prepare(
      "UPDATE users SET cloud_sync_enabled = ?, cloud_sync_enabled_at = ? WHERE id = ?",
    )
      .bind(enabled, enabledAt, user.id)
      .run();
    return json({
      ok: true,
      user: { id: user.id, cloudSyncEnabled: Boolean(enabled) },
    });
  }
  return json({ ok: false, error: "method-not-allowed" }, 405);
}

async function handleMeetings(request, env, user, meetingId, audio) {
  const syncError = requireCloudSync(user);
  if (syncError) return json({ ok: false, error: syncError.error }, syncError.status);

  if (!meetingId && request.method === "GET") {
    const rows = (
      await env.MEETINGS.prepare(
        `SELECT id, title, started_at AS startedAt, ended_at AS endedAt, updated_at AS updatedAt,
                audio_object_key AS audioObjectKey
           FROM meetings
          WHERE owner_id = ? AND deleted_at IS NULL
          ORDER BY started_at DESC`,
      )
        .bind(user.id)
        .all()
    ).results.map((row) => ({
      id: row.id,
      title: row.title,
      startedAt: row.startedAt,
      endedAt: row.endedAt,
      updatedAt: row.updatedAt,
      hasAudio: Boolean(row.audioObjectKey),
    }));
    return json({ ok: true, meetings: rows });
  }

  if (!meetingId) return json({ ok: false, error: "not-found" }, 404);

  if (audio) {
    const meeting = await env.MEETINGS.prepare(
      "SELECT * FROM meetings WHERE id = ? AND owner_id = ? AND deleted_at IS NULL",
    )
      .bind(meetingId, user.id)
      .first();
    if (!meeting) return json({ ok: false, error: "not-found" }, 404);
    if (!audioStoreReady(env)) return json({ ok: false, error: "audio-store-unavailable" }, 503);

    if (request.method === "PUT") {
      const contentType = (request.headers.get("Content-Type") || "application/octet-stream").split(";")[0].trim();
      if (!ALLOWED_AUDIO_TYPES.has(contentType)) {
        return json({ ok: false, error: "unsupported-audio-type" }, 415);
      }
      const length = Number(request.headers.get("Content-Length") || "0");
      if (length > MAX_AUDIO_BYTES) return json({ ok: false, error: "payload-too-large" }, 413);
      const bytes = await request.arrayBuffer();
      if (bytes.byteLength > MAX_AUDIO_BYTES) return json({ ok: false, error: "payload-too-large" }, 413);
      const key = audioObjectKey(user.id, meetingId);
      await env.AUDIO.put(key, bytes, { httpMetadata: { contentType } });
      await env.MEETINGS.prepare(
        "UPDATE meetings SET audio_object_key = ?, audio_content_type = ?, audio_bytes = ?, updated_at = ? WHERE id = ? AND owner_id = ?",
      )
        .bind(key, contentType, bytes.byteLength, nowIso(), meetingId, user.id)
        .run();
      return json({ ok: true, audio: { objectKey: key, contentType, bytes: bytes.byteLength } });
    }

    if (request.method === "GET") {
      if (!meeting.audio_object_key) return json({ ok: false, error: "not-found" }, 404);
      const object = await env.AUDIO.get(meeting.audio_object_key);
      if (!object) return json({ ok: false, error: "not-found" }, 404);
      return new Response(object.body, {
        status: 200,
        headers: {
          ...SECURITY_HEADERS,
          "Content-Type": meeting.audio_content_type || "application/octet-stream",
          "Content-Length": String(meeting.audio_bytes || object.size || ""),
        },
      });
    }

    if (request.method === "DELETE") {
      if (meeting.audio_object_key) await env.AUDIO.delete(meeting.audio_object_key);
      await env.MEETINGS.prepare(
        "UPDATE meetings SET audio_object_key = NULL, audio_content_type = NULL, audio_bytes = NULL, updated_at = ? WHERE id = ? AND owner_id = ?",
      )
        .bind(nowIso(), meetingId, user.id)
        .run();
      return json({ ok: true });
    }

    return json({ ok: false, error: "method-not-allowed" }, 405);
  }

  if (request.method === "GET") {
    const meeting = await loadMeeting(env, user.id, meetingId);
    if (!meeting) return json({ ok: false, error: "not-found" }, 404);
    return json({ ok: true, meeting });
  }

  if (request.method === "PUT") {
    const parsed = await readJson(request);
    if (parsed.error) return json({ ok: false, error: parsed.error }, parsed.status);
    const saved = await saveMeeting(env, user.id, meetingId, parsed.body);
    if (saved.error) return json({ ok: false, error: saved.error }, saved.status);
    return json({ ok: true, meeting: saved.meeting });
  }

  if (request.method === "DELETE") {
    const meeting = await env.MEETINGS.prepare(
      "SELECT audio_object_key FROM meetings WHERE id = ? AND owner_id = ? AND deleted_at IS NULL",
    )
      .bind(meetingId, user.id)
      .first();
    if (!meeting) return json({ ok: false, error: "not-found" }, 404);
    if (meeting.audio_object_key && audioStoreReady(env)) {
      await env.AUDIO.delete(meeting.audio_object_key);
    }
    await env.MEETINGS.batch([
      env.MEETINGS.prepare("DELETE FROM recap_notes WHERE meeting_id = ? AND owner_id = ?").bind(meetingId, user.id),
      env.MEETINGS.prepare("DELETE FROM transcript_lines WHERE meeting_id = ? AND owner_id = ?").bind(meetingId, user.id),
      env.MEETINGS.prepare("DELETE FROM speakers WHERE meeting_id = ? AND owner_id = ?").bind(meetingId, user.id),
      env.MEETINGS.prepare(
        "UPDATE meetings SET deleted_at = ?, audio_object_key = NULL, audio_content_type = NULL, audio_bytes = NULL, updated_at = ? WHERE id = ? AND owner_id = ?",
      ).bind(nowIso(), nowIso(), meetingId, user.id),
    ]);
    return json({ ok: true });
  }

  return json({ ok: false, error: "method-not-allowed" }, 405);
}

async function handleHealth(env) {
  let meetings = false;
  if (env.MEETINGS) {
    try {
      const row = await env.MEETINGS.prepare("SELECT id FROM schema_migrations WHERE id = ?").bind("0001_init").first();
      meetings = Boolean(row);
    } catch {
      meetings = false;
    }
  }
  return json({
    ok: true,
    service: "takt-api",
    meetingStore: meetings ? "d1" : "unavailable",
    audioStore: audioStoreReady(env) ? "r2" : "unavailable",
    auth: env.SESSION_SECRET ? "session" : "unavailable",
    appleClientId: allowedAppleAudiences(env)[0],
  });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const ip = clientIp(request);

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: SECURITY_HEADERS });
    }

    if (url.pathname === "/v1/health" && (request.method === "GET" || request.method === "HEAD")) {
      return handleHealth(env);
    }

    if (url.pathname === "/v1/auth/apple" && request.method === "POST") {
      if (await rateLimited("auth", ip, AUTH_RATE_LIMIT, env)) {
        return json({ ok: false, error: "rate-limited" }, 429, { "Retry-After": String(RATE_WINDOW_SECONDS) });
      }
      return handleAuthApple(request, env);
    }

    if (await rateLimited("api", ip, API_RATE_LIMIT, env)) {
      return json({ ok: false, error: "rate-limited" }, 429, { "Retry-After": String(RATE_WINDOW_SECONDS) });
    }

    const auth = await requireUser(request, env);
    if (auth.error) return json({ ok: false, error: auth.error }, auth.status);

    if (url.pathname === "/v1/account" || url.pathname === "/v1/account/sync") {
      return handleAccount(request, env, auth.user);
    }

    const meetingMatch = url.pathname.match(/^\/v1\/meetings(?:\/([^/]+))?(?:\/(audio))?$/);
    if (meetingMatch) {
      return handleMeetings(request, env, auth.user, meetingMatch[1] || null, meetingMatch[2] === "audio");
    }

    return json({ ok: false, error: "not-found" }, 404);
  },
};

export {
  issueSession,
  verifyAppleIdentityToken,
  audioObjectKey,
};
