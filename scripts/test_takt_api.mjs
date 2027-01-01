#!/usr/bin/env node
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";
import worker from "../workers/api.js";
import { applyMigration, createD1, createR2, makeAppleFixture } from "./takt_api_test_support.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const migration = readFileSync(join(root, "workers/api/migrations/0001_init.sql"), "utf8");

function envWith({ r2 = true, apple } = {}) {
  const sqlite = new DatabaseSync(":memory:");
  applyMigration(sqlite, migration);
  return {
    MEETINGS: createD1(sqlite),
    AUDIO: r2 ? createR2() : undefined,
    SESSION_SECRET: "test-session-secret-not-for-production",
    APPLE_CLIENT_ID: "com.presentationtimer.PresentationTimer",
    APPLE_JWKS: apple?.jwks,
  };
}

async function call(env, path, { method = "GET", token, body, headers } = {}) {
  const requestHeaders = { ...(headers || {}) };
  if (token) requestHeaders.Authorization = "Bearer " + token;
  let payload;
  if (body !== undefined && !(body instanceof ArrayBuffer) && !Buffer.isBuffer(body) && typeof body !== "string") {
    requestHeaders["Content-Type"] = requestHeaders["Content-Type"] || "application/json";
    payload = JSON.stringify(body);
  } else {
    payload = body;
  }
  const response = await worker.fetch(
    new Request("https://api.takt-it.com" + path, {
      method,
      headers: requestHeaders,
      body: payload,
    }),
    env,
  );
  const contentType = response.headers.get("content-type") || "";
  const data = contentType.includes("application/json") ? await response.json() : Buffer.from(await response.arrayBuffer());
  return { status: response.status, headers: response.headers, data };
}

async function signIn(env, apple, sub = "apple-user-1") {
  const now = Math.floor(Date.now() / 1000);
  const identityToken = await apple.sign({
    iss: "https://appleid.apple.com",
    aud: "com.presentationtimer.PresentationTimer",
    exp: now + 600,
    iat: now,
    sub,
    nonce: "nonce-1",
  });
  const result = await call(env, "/v1/auth/apple", {
    method: "POST",
    body: { identityToken, nonce: "nonce-1" },
  });
  assert.equal(result.status, 200, JSON.stringify(result.data));
  return result.data;
}

const apple = await makeAppleFixture();

{
  const env = envWith({ apple });
  const health = await call(env, "/v1/health");
  assert.equal(health.status, 200);
  assert.equal(health.data.meetingStore, "d1");
  assert.equal(health.data.audioStore, "r2");
  assert.equal(health.data.auth, "session");
}

{
  const env = envWith({ apple, r2: false });
  const health = await call(env, "/v1/health");
  assert.equal(health.data.audioStore, "unavailable");
}

{
  const env = envWith({ apple });
  const denied = await call(env, "/v1/meetings");
  assert.equal(denied.status, 401);
  const forged = await call(env, "/v1/auth/apple", {
    method: "POST",
    body: { identityToken: "not-a-token" },
  });
  assert.equal(forged.status, 401);
}

{
  const env = envWith({ apple });
  const session = await signIn(env, apple);
  assert.equal(session.user.cloudSyncEnabled, false);

  const blocked = await call(env, "/v1/meetings", { token: session.token });
  assert.equal(blocked.status, 403);
  assert.equal(blocked.data.error, "cloud-sync-off");

  const enabled = await call(env, "/v1/account/sync", {
    method: "PUT",
    token: session.token,
    body: { cloudSyncEnabled: true },
  });
  assert.equal(enabled.status, 200);
  assert.equal(enabled.data.user.cloudSyncEnabled, true);

  const meetingId = "11111111-1111-1111-1111-111111111111";
  const saved = await call(env, "/v1/meetings/" + meetingId, {
    method: "PUT",
    token: session.token,
    body: {
      title: "Design review",
      startedAt: "2027-01-01T12:00:00.000Z",
      endedAt: "2027-01-01T12:30:00.000Z",
      source: "iPhoneMicrophone",
      consentGrantedAt: "2027-01-01T11:59:00.000Z",
      speakers: [{ speakerIndex: 1, displayName: "Ada" }],
      lines: [
        {
          id: "22222222-2222-2222-2222-222222222222",
          spokenAt: "2027-01-01T12:01:00.000Z",
          text: "Ship the listener.",
          isFinal: true,
          speakerIndex: 1,
          speakerLabel: "Ada",
          turnIndex: 1,
        },
      ],
      interpretation: {
        summary: "The room agreed to ship the listener.",
        decisions: [
          {
            id: "33333333-3333-3333-3333-333333333333",
            text: "Ship the listener.",
            sourceID: "22222222-2222-2222-2222-222222222222",
            sourceLabel: "Ada",
          },
        ],
        actions: [],
        openQuestions: [],
        remembered: [],
        generatedAt: "2027-01-01T12:31:00.000Z",
      },
    },
  });
  assert.equal(saved.status, 200, JSON.stringify(saved.data));
  assert.equal(saved.data.meeting.speakers[0].displayName, "Ada");
  assert.equal(saved.data.meeting.lines[0].text, "Ship the listener.");
  assert.equal(saved.data.meeting.recapNotes.some((note) => note.kind === "decision"), true);

  const listed = await call(env, "/v1/meetings", { token: session.token });
  assert.equal(listed.data.meetings.length, 1);

  const audioBytes = Buffer.from("caf-bytes");
  const uploaded = await call(env, "/v1/meetings/" + meetingId + "/audio", {
    method: "PUT",
    token: session.token,
    headers: { "Content-Type": "audio/x-caf" },
    body: audioBytes,
  });
  assert.equal(uploaded.status, 200, JSON.stringify(uploaded.data));
  const downloaded = await call(env, "/v1/meetings/" + meetingId + "/audio", { token: session.token });
  assert.equal(downloaded.status, 200);
  assert.equal(downloaded.data.toString(), "caf-bytes");

  const other = await signIn(env, apple, "apple-user-2");
  await call(env, "/v1/account/sync", {
    method: "PUT",
    token: other.token,
    body: { cloudSyncEnabled: true },
  });
  const stolen = await call(env, "/v1/meetings/" + meetingId, { token: other.token });
  assert.equal(stolen.status, 404);

  const removed = await call(env, "/v1/meetings/" + meetingId, { method: "DELETE", token: session.token });
  assert.equal(removed.status, 200);
  const missing = await call(env, "/v1/meetings/" + meetingId, { token: session.token });
  assert.equal(missing.status, 404);
}

{
  const env = envWith({ apple, r2: false });
  const session = await signIn(env, apple);
  await call(env, "/v1/account/sync", {
    method: "PUT",
    token: session.token,
    body: { cloudSyncEnabled: true },
  });
  const meetingId = "44444444-4444-4444-4444-444444444444";
  await call(env, "/v1/meetings/" + meetingId, {
    method: "PUT",
    token: session.token,
    body: { title: "No audio store", startedAt: "2027-01-01T12:00:00.000Z", lines: [] },
  });
  const uploaded = await call(env, "/v1/meetings/" + meetingId + "/audio", {
    method: "PUT",
    token: session.token,
    headers: { "Content-Type": "audio/x-caf" },
    body: Buffer.from("caf-bytes"),
  });
  assert.equal(uploaded.status, 503);
  assert.equal(uploaded.data.error, "audio-store-unavailable");
}

console.log("takt api tests passed");
