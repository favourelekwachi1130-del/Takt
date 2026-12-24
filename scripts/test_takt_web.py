#!/usr/bin/env python3
"""Checks for the local takt-it.com site. Run from the repo root:

    python3 scripts/test_takt_web.py
"""

from __future__ import annotations

import json
import sys
import threading
import unittest
from http.client import HTTPConnection
from http.server import ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from serve_takt_web import AASA_PATH, SITE_ROOT, TaktSiteHandler

FORBIDDEN_HERO = (
    "whisperkit",
    "whisper kit",
    "fluidaudio",
    "fluid audio",
    "speakermix",
    "lorem",
    "welcome to your app",
)


class TaktWebTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), TaktSiteHandler)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.port = cls.server.server_address[1]

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()

    def fetch(self, path: str) -> tuple[int, dict[str, str], bytes]:
        conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request("GET", path)
        response = conn.getresponse()
        headers = {key.lower(): value for key, value in response.getheaders()}
        body = response.read()
        status = response.status
        conn.close()
        return status, headers, body

    def test_home_is_the_public_face(self) -> None:
        status, headers, body = self.fetch("/")
        text = body.decode("utf-8")
        self.assertEqual(status, 200)
        self.assertIn("text/html", headers.get("content-type", ""))
        self.assertIn("Keep the time. Hear the room.", text)
        self.assertIn("local-first", text.lower())
        self.assertIn("Messages", text)
        self.assertIn("Dynamic Island", text)
        self.assertIn("MagSafe", text)
        self.assertIn("Grok", text)
        self.assertIn("does not claim that model is installed", text)
        self.assertIn("takt-it.com", text)
        self.assertNotIn("takt-app.org", text)
        lowered = text.lower()
        for needle in FORBIDDEN_HERO:
            self.assertNotIn(needle, lowered)

    def test_privacy_and_import_pages_exist(self) -> None:
        privacy_status, _, privacy = self.fetch("/privacy/")
        import_status, _, imported = self.fetch("/import/")
        self.assertEqual(privacy_status, 200)
        self.assertEqual(import_status, 200)
        self.assertIn("The meeting stays on the iPhone.", privacy.decode("utf-8"))
        imported_text = imported.decode("utf-8")
        self.assertIn("This link opens in Takt.", imported_text)
        self.assertIn("takt-it.com", imported_text)
        self.assertNotIn("takt-app.org", imported_text)

    def test_import_redirect_keeps_query(self) -> None:
        conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request("GET", "/import?p=abc")
        response = conn.getresponse()
        self.assertEqual(response.status, 308)
        self.assertEqual(response.getheader("Location"), "/import/?p=abc")
        conn.close()

    def test_aasa_is_json(self) -> None:
        status, headers, body = self.fetch(AASA_PATH)
        self.assertEqual(status, 200)
        self.assertIn("application/json", headers.get("content-type", ""))
        payload = json.loads(body.decode("utf-8"))
        paths = payload["applinks"]["details"][0]["paths"]
        self.assertIn("/import", paths)

    def test_site_files_are_not_a_single_page(self) -> None:
        required = [
            "index.html",
            "styles.css",
            "site.js",
            "privacy/index.html",
            "import/index.html",
            "404.html",
            "favicon.svg",
        ]
        for relative in required:
            self.assertTrue((SITE_ROOT / relative).is_file(), relative)

    def test_hero_does_not_claim_an_installed_child_model(self) -> None:
        text = (SITE_ROOT / "index.html").read_text(encoding="utf-8").lower()
        self.assertNotIn("grok is installed", text)
        self.assertNotIn("child model is running", text)
        self.assertIn("rooted", text)

    def test_canonical_host_is_takt_it_com(self) -> None:
        sitemap = (SITE_ROOT / "sitemap.xml").read_text(encoding="utf-8")
        robots = (SITE_ROOT / "robots.txt").read_text(encoding="utf-8")
        self.assertIn("https://takt-it.com/", sitemap)
        self.assertIn("https://takt-it.com/sitemap.xml", robots)
        self.assertNotIn("takt-app.org", sitemap)
        self.assertNotIn("takt-app.org", robots)


if __name__ == "__main__":
    unittest.main()
