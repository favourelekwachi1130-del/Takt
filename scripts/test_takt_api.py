#!/usr/bin/env python3
"""API tests for the Takt Worker contract.

Local contract tests run in Node against workers/api.js with a real SQLite
store. Optional live checks hit TAKT_API_BASE when that host is reachable.

    python3 scripts/test_takt_api.py
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import unittest
import urllib.error
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
NODE_TEST = REPO_ROOT / "scripts" / "test_takt_api.mjs"
MIGRATION = REPO_ROOT / "workers" / "api" / "migrations" / "0001_init.sql"
WORKER = REPO_ROOT / "workers" / "api.js"


class TaktApiContractTests(unittest.TestCase):
    def test_schema_covers_meetings_speakers_lines_recap_and_ownership(self) -> None:
        sql = MIGRATION.read_text(encoding="utf-8")
        for table in ("users", "meetings", "speakers", "transcript_lines", "recap_notes"):
            self.assertIn(f"CREATE TABLE IF NOT EXISTS {table}", sql)
        self.assertIn("owner_id", sql)
        self.assertIn("apple_sub", sql)
        self.assertIn("cloud_sync_enabled INTEGER NOT NULL DEFAULT 0", sql)
        self.assertIn("audio_object_key", sql)

    def test_worker_source_keeps_sync_off_and_secrets_out(self) -> None:
        source = WORKER.read_text(encoding="utf-8")
        self.assertIn("cloud-sync-off", source)
        self.assertIn("audio-store-unavailable", source)
        self.assertIn("appleid.apple.com", source)
        self.assertIn("SESSION_SECRET", source)
        self.assertNotIn("BEGIN PRIVATE KEY", source)
        self.assertNotIn("password", source.lower())

    def test_node_contract_suite(self) -> None:
        completed = subprocess.run(
            ["node", str(NODE_TEST)],
            cwd=REPO_ROOT,
            check=False,
            capture_output=True,
            text=True,
        )
        if completed.returncode != 0:
            self.fail(completed.stdout + completed.stderr)
        self.assertIn("takt api tests passed", completed.stdout)


class TaktApiLiveTests(unittest.TestCase):
    base = os.environ.get("TAKT_API_BASE", "").rstrip("/")

    @classmethod
    def setUpClass(cls) -> None:
        if not cls.base:
            raise unittest.SkipTest("TAKT_API_BASE is not set")

    def fetch(self, path: str, method: str = "GET", body: dict | None = None) -> tuple[int, dict]:
        data = None if body is None else json.dumps(body).encode("utf-8")
        headers = {"User-Agent": "TaktAPITest/1.0", "Accept": "application/json"}
        if body is not None:
            headers["Content-Type"] = "application/json"
        request = urllib.request.Request(
            self.base + path,
            data=data,
            method=method,
            headers=headers,
        )
        try:
            with urllib.request.urlopen(request, timeout=15) as response:
                payload = json.loads(response.read().decode("utf-8"))
                return response.status, payload
        except urllib.error.HTTPError as error:
            raw = error.read().decode("utf-8")
            try:
                payload = json.loads(raw)
            except json.JSONDecodeError:
                payload = {"ok": False, "error": raw.strip() or f"http-{error.code}"}
            return error.code, payload

    def test_live_health_and_auth_gate(self) -> None:
        status, health = self.fetch("/v1/health")
        self.assertEqual(status, 200)
        self.assertTrue(health["ok"])
        self.assertEqual(health["service"], "takt-api")
        self.assertEqual(health["meetingStore"], "d1")
        denied_status, denied = self.fetch("/v1/meetings")
        self.assertEqual(denied_status, 401)
        self.assertEqual(denied["error"], "unauthorized")
        forged_status, forged = self.fetch(
            "/v1/auth/apple",
            method="POST",
            body={"identityToken": "forged"},
        )
        self.assertEqual(forged_status, 401)
        self.assertIn(forged["error"], {"invalid-identity-token", "unknown-apple-key"})


if __name__ == "__main__":
    unittest.main()
