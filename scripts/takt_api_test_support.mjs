import { DatabaseSync } from "node:sqlite";
import { webcrypto } from "node:crypto";

if (!globalThis.crypto) globalThis.crypto = webcrypto;
if (!globalThis.caches) {
  const store = new Map();
  globalThis.caches = {
    default: {
      async match(request) {
        const hit = store.get(request.url);
        return hit ? hit.clone() : undefined;
      },
      async put(request, response) {
        store.set(request.url, response.clone());
      },
    },
  };
}

function normalizeSql(sql) {
  return sql.replace(/\s+/g, " ").trim();
}

export function createD1(sqlite) {
  function statement(sql, params = []) {
    return {
      bind(...next) {
        return statement(sql, next);
      },
      async first() {
        const row = sqlite.prepare(sql).get(...params);
        return row || null;
      },
      async all() {
        return { results: sqlite.prepare(sql).all(...params) };
      },
      async run() {
        const result = sqlite.prepare(sql).run(...params);
        return { success: true, meta: { changes: result.changes } };
      },
      sql,
      params,
    };
  }

  return {
    prepare(sql) {
      return statement(normalizeSql(sql) === sql ? sql : sql);
    },
    async batch(statements) {
      sqlite.exec("BEGIN");
      try {
        const results = [];
        for (const item of statements) {
          results.push(await item.run());
        }
        sqlite.exec("COMMIT");
        return results;
      } catch (error) {
        sqlite.exec("ROLLBACK");
        throw error;
      }
    },
  };
}

export function createR2() {
  const objects = new Map();
  return {
    objects,
    async put(key, value, options = {}) {
      const bytes = value instanceof ArrayBuffer ? new Uint8Array(value) : new Uint8Array(value);
      objects.set(key, {
        bytes,
        contentType: options.httpMetadata?.contentType || "application/octet-stream",
      });
    },
    async get(key) {
      const hit = objects.get(key);
      if (!hit) return null;
      return {
        body: hit.bytes,
        size: hit.bytes.byteLength,
      };
    },
    async delete(key) {
      objects.delete(key);
    },
  };
}

export function applyMigration(sqlite, sql) {
  sqlite.exec(sql);
}

export async function makeAppleFixture() {
  const keys = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );
  const jwk = await crypto.subtle.exportKey("jwk", keys.publicKey);
  jwk.kid = "takt-test-key";
  jwk.alg = "RS256";
  jwk.use = "sig";

  async function sign(payload) {
    const header = Buffer.from(JSON.stringify({ alg: "RS256", kid: jwk.kid, typ: "JWT" })).toString("base64url");
    const body = Buffer.from(JSON.stringify(payload)).toString("base64url");
    const signature = await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5",
      keys.privateKey,
      new TextEncoder().encode(header + "." + body),
    );
    return header + "." + body + "." + Buffer.from(signature).toString("base64url");
  }

  return { jwks: { keys: [jwk] }, sign };
}
