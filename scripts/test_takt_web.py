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
from turnstile_gate import DUMMY_TOKEN, START_RATE_LIMIT, reset_rate_limits, reset_used_tokens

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

    def setUp(self) -> None:
        reset_used_tokens()
        reset_rate_limits()

    def fetch(self, path: str, cookie: str | None = None) -> tuple[int, dict[str, str], bytes]:
        conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
        headers = {"Cookie": cookie} if cookie else {}
        conn.request("GET", path, headers=headers)
        response = conn.getresponse()
        response_headers = {key.lower(): value for key, value in response.getheaders()}
        body = response.read()
        status = response.status
        conn.close()
        return status, response_headers, body

    def grant_cookie(self) -> str:
        status, headers, body = self.post_json("/api/turnstile/verify", {"token": DUMMY_TOKEN})
        self.assertEqual(status, 200)
        self.assertTrue(body["ok"])
        cookie = headers.get("set-cookie", "").split(";", 1)[0]
        self.assertTrue(cookie.startswith("takt_visit="))
        return cookie

    def fetch_granted(self, path: str) -> tuple[int, dict[str, str], bytes]:
        return self.fetch(path, cookie=self.grant_cookie())

    def post_json(self, path: str, payload: dict) -> tuple[int, dict[str, str], dict]:
        raw = json.dumps(payload).encode("utf-8")
        conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request("POST", path, body=raw, headers={"Content-Type": "application/json"})
        response = conn.getresponse()
        headers = {key.lower(): value for key, value in response.getheaders()}
        body = json.loads(response.read().decode("utf-8"))
        status = response.status
        conn.close()
        return status, headers, body

    def test_home_is_the_public_face(self) -> None:
        status, headers, body = self.fetch_granted("/")
        text = body.decode("utf-8")
        self.assertEqual(status, 200)
        self.assertIn("text/html", headers.get("content-type", ""))
        self.assertIn("Keep the time. Hear the room.", text)
        self.assertIn("local-first", text.lower())
        self.assertIn("Messages", text)
        self.assertIn("Dynamic Island", text)
        self.assertIn('href="/taktdock/"', text)
        self.assertIn("TaktDock", text)
        self.assertNotIn("MagSafe", text)
        self.assertNotIn('id="magsafe"', text)
        self.assertNotIn('id="magsafeStage"', text)
        self.assertNotIn('class="magsafe-chapter"', text)
        self.assertNotIn("Coming soon for iPhone. We're still waiting to hold the hardware.", text)
        self.assertIn('href="/import/"', text)
        self.assertIn("Shared plans", text)
        self.assertNotIn("A microphone for the table.", text)
        self.assertNotIn("hear a meeting from the table", text)
        meetings = text.split('id="meetings"', 1)[1].split('id="local"', 1)[0]
        self.assertNotIn("MagSafe", meetings)
        self.assertNotIn("magsafe-light.png", text)
        self.assertNotIn("magsafe-dark.png", text)
        self.assertIn("Grok", text)
        self.assertIn("does not claim that model is installed", text)
        self.assertIn("takt-it.com", text)
        self.assertIn("A shared plan opens in Takt on iPhone once the App Store build is available.", text)
        self.assertNotIn("Personal Team", text)
        self.assertNotIn("Associated Domains", text)
        self.assertIn('data-appearance="light"', text)
        self.assertIn('class="appearance"', text)
        self.assertIn("Start the minute", text)
        self.assertIn('id="visitGate"', text)
        self.assertIn('id="turnstileWidget"', text)
        self.assertIn('id="turnstileStatus"', text)
        self.assertIn("Confirm this visit", text)
        self.assertIn("Built for iPhone", text)
        self.assertIn('id="talks"', text)
        self.assertIn('id="meetings"', text)
        self.assertIn('id="duo"', text)
        self.assertIn('id="local"', text)
        duo = text.split('id="duo"', 1)[1].split('id="local"', 1)[0]
        self.assertIn("the fold decides the layout", duo.lower())
        self.assertIn("Laptop pose", duo)
        self.assertIn("Productivity", duo)
        self.assertNotIn('src="/screens/duo-home.png"', duo)
        self.assertIn('src="/screens/duo-open.png"', duo)
        self.assertIn('src="/screens/duo-talk.png"', duo)
        self.assertIn('src="/screens/duo-outer.png"', duo)
        self.assertIn("data-duo-pair", text)
        self.assertIn("data-duo-stage", duo)
        self.assertIn('id="duoViewport"', duo)
        self.assertIn('src="/duo/main.js"', text)
        self.assertIn('data-duo-mode="outer"', duo)
        self.assertIn('data-duo-mode="inner"', duo)
        self.assertIn('data-duo-mode="book"', duo)
        self.assertIn('data-duo-mode="laptop"', duo)
        self.assertIn("Catch the bounce to show Takt open on iPhone Duo", text)
        self.assertIn("Choose a mode and the phone folds to match.", duo)
        self.assertIn('src="/mark/takt-mark-light.png"', text)
        self.assertIn('src="/mark/takt-mark-dark.png"', text)
        self.assertIn('src="/screens/talks-light.png"', text)
        self.assertIn('src="/screens/timer-light.png"', text)
        self.assertIn('src="/screens/meetings-light.png"', text)
        self.assertIn('src="/site.js"', text)
        self.assertNotIn("<script>", text)
        self.assertNotIn('class="kicker"', text)
        self.assertNotIn('class="card"', text)
        self.assertNotIn("/images/", text)
        self.assertNotIn("talk-phone-timer.jpg", text)
        self.assertNotIn("island-glance.jpg", text)
        self.assertNotIn("meeting-table.jpg", text)
        self.assertNotIn("Universal Links need the domain live", text)
        self.assertNotIn("takt-app.org", text)
        lowered = text.lower()
        for needle in FORBIDDEN_HERO:
            self.assertNotIn(needle, lowered)

    def test_magsafe_is_its_own_page(self) -> None:
        status, headers, body = self.fetch("/taktdock/")
        text = body.decode("utf-8")
        self.assertEqual(status, 200)
        self.assertIn("text/html", headers.get("content-type", ""))
        self.assertIn("no-store", headers.get("cache-control", ""))
        self.assertNotIn("private", headers.get("cache-control", ""))
        self.assertIn("<title>TaktDock — Takt</title>", text)
        self.assertIn('class="magsafe-page"', text)
        self.assertIn('id="magsafe-heading">TaktDock</h1>', text)
        self.assertIn(">TaktDock</a>", text)
        self.assertNotIn(">MagSafe<", text)
        self.assertIn("Coming soon for iPhone. We're still waiting to hold the hardware.", text)
        self.assertIn("TaktDock is coming soon for iPhone. We're still waiting to hold the hardware.", text)
        self.assertIn("Tap the phone to replay.", text)
        self.assertIn('href="/privacy/"', text)
        self.assertIn('href="/import/"', text)
        self.assertNotIn("A MagSafe desk listener for iPhone.", text)
        self.assertNotIn("The hardware is not in hand yet.", text)
        self.assertIn('class="soon"', text)
        self.assertIn('id="magsafeStage"', text)
        self.assertIn('class="magsafe-stage is-away"', text)
        self.assertIn('class="magsafe-phone"', text)
        self.assertIn('class="magsafe-screen"', text)
        self.assertIn('class="magsafe-island"', text)
        self.assertIn('class="magsafe-logo magsafe-logo-on-dark"', text)
        self.assertIn('class="magsafe-logo magsafe-logo-on-light"', text)
        self.assertIn('class="magsafe-logo-wrap"', text)
        self.assertIn('class="magsafe-shine"', text)
        self.assertIn('src="/mark/takt-mark-dark.png"', text)
        self.assertIn('src="/mark/takt-mark-light.png"', text)
        self.assertIn('class="magsafe-wave"', text)
        self.assertIn('class="magsafe-wave magsafe-wave-later"', text)
        self.assertIn("Replay the TaktDock alignment", text)
        self.assertIn('href="/"', text)
        self.assertIn('src="/mark/takt-mark-light.png"', text)
        self.assertIn('src="/site.js"', text)
        self.assertIn('data-appearance="light"', text)
        self.assertNotIn('id="visitGate"', text)
        self.assertNotIn('id="turnstileWidget"', text)
        self.assertNotIn("Confirm this visit", text)
        self.assertNotIn("A microphone for the table.", text)
        self.assertNotIn("hear a meeting from the table", text)
        self.assertNotIn("<script>", text)
        self.assertNotIn("magsafe-light.png", text)
        self.assertNotIn("magsafe-dark.png", text)

        conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request("GET", "/taktdock")
        response = conn.getresponse()
        self.assertEqual(response.status, 308)
        self.assertEqual(response.getheader("Location"), "/taktdock/")
        conn.close()

        for old_path in ("/magsafe", "/magsafe/"):
            conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
            conn.request("GET", old_path)
            response = conn.getresponse()
            self.assertEqual(response.status, 308, old_path)
            self.assertEqual(response.getheader("Location"), "/taktdock/", old_path)
            conn.close()

    def test_privacy_and_import_pages_exist(self) -> None:
        privacy_status, privacy_headers, privacy = self.fetch("/privacy/")
        import_status, _, imported = self.fetch_granted("/import/")
        self.assertEqual(privacy_status, 200)
        self.assertEqual(import_status, 200)
        privacy_text = privacy.decode("utf-8")
        self.assertIn("The meeting stays on the iPhone unless you turn on cloud sync.", privacy_text)
        self.assertIn("Cloud meeting sync is optional and stays off until you turn it on.", privacy_text)
        self.assertIn("Sign in with Apple", privacy_text)
        self.assertIn("There is no Takt password.", privacy_text)
        self.assertIn("Cloudflare Turnstile", privacy_text)
        self.assertIn("The main Takt pages use Cloudflare Turnstile. Privacy and TaktDock do not.", privacy_text)
        self.assertNotIn('id="visitGate"', privacy_text)
        self.assertNotIn('id="turnstileWidget"', privacy_text)
        self.assertNotIn("Confirm this visit", privacy_text)
        self.assertIn("does not claim that model is installed", privacy_text)
        self.assertIn('class="group"', privacy_text)
        self.assertIn('data-appearance="light"', privacy_text)
        self.assertIn('data-privacy-public="true"', privacy_text)
        self.assertIn('src="/mark/takt-mark-light.png"', privacy_text)
        self.assertIn('src="/site.js"', privacy_text)
        self.assertNotIn("<script>", privacy_text)
        self.assertIn("no-store", privacy_headers.get("cache-control", ""))
        self.assertNotIn("private", privacy_headers.get("cache-control", ""))
        imported_text = imported.decode("utf-8")
        self.assertIn('id="visitGate"', imported_text)
        self.assertIn("This link opens in Takt.", imported_text)
        self.assertIn("takt-it.com", imported_text)
        self.assertIn("This link opens the schedule in Takt on iPhone.", imported_text)
        self.assertIn("Open the same takt-it.com link again after Takt is installed.", imported_text)
        self.assertNotIn("Personal-team Debug builds", imported_text)
        self.assertNotIn("Associated Domains", imported_text)
        self.assertIn(">TaktDock</a>", privacy_text)
        self.assertIn(">TaktDock</a>", imported_text)
        self.assertIn(">Shared plans</a>", privacy_text)
        missing_status, _, missing = self.fetch_granted("/missing-page")
        self.assertEqual(missing_status, 404)
        missing_text = missing.decode("utf-8")
        self.assertIn("That page is not here.", missing_text)
        self.assertIn("Takt’s public pages are home, TaktDock, privacy, and shared plans.", missing_text)
        self.assertIn(">TaktDock</a>", missing_text)
        self.assertIn("The App Store listing is not published yet.", imported_text)
        self.assertIn('class="group"', imported_text)
        self.assertIn('data-appearance="light"', imported_text)
        self.assertIn('src="/mark/takt-mark-light.png"', imported_text)
        self.assertNotIn("takt-app.org", imported_text)
        self.assertNotIn("apple-itunes-app", imported_text)
        self.assertNotIn('content="app-id=APPSTORE_NUMERIC_ID"', imported_text)
        self.assertIn('src="/site.js"', imported_text)
        self.assertIn('src="/import.js"', imported_text)
        self.assertNotIn("<script>", imported_text)
        script_status, _, script = self.fetch_granted("/import.js")
        self.assertEqual(script_status, 200)
        script_text = script.decode("utf-8")
        self.assertIn("textContent", script_text)
        self.assertIn("/id[0-9]{6,12}$/", script_text)
        self.assertNotIn("innerHTML", script_text)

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
        self.assertEqual(
            payload["applinks"]["details"][0]["appID"],
            "45X2FH2J64.com.presentationtimer.PresentationTimer",
        )
        paths = payload["applinks"]["details"][0]["paths"]
        self.assertIn("/import", paths)

    def test_site_files_are_not_a_single_page(self) -> None:
        required = [
            "index.html",
            "styles.css",
            "site.js",
            "duo/main.js",
            "duo/ui.js",
            "duo/assets/iPhone_Duo_Render.usdc",
            "privacy/index.html",
            "taktdock/index.html",
            "import/index.html",
            "404.html",
            "challenge.html",
            "favicon.svg",
            "import.js",
            "screens/talks-light.png",
            "screens/talks-dark.png",
            "screens/timer-light.png",
            "screens/timer-dark.png",
            "screens/meetings-light.png",
            "screens/meetings-dark.png",
            "screens/duo-outer.png",
            "screens/duo-home.png",
            "screens/duo-open.png",
            "screens/duo-talk.png",
            "mark/takt-mark-light.png",
            "mark/takt-mark-dark.png",
            "_headers",
            "_redirects",
        ]
        for relative in required:
            self.assertTrue((SITE_ROOT / relative).is_file(), relative)
        self.assertFalse((SITE_ROOT / "images").exists())

    def test_hero_does_not_claim_an_installed_child_model(self) -> None:
        text = (SITE_ROOT / "index.html").read_text(encoding="utf-8").lower()
        self.assertNotIn("grok is installed", text)
        self.assertNotIn("child model is running", text)
        self.assertIn("rooted", text)

    def test_light_is_the_default_appearance(self) -> None:
        css = (SITE_ROOT / "styles.css").read_text(encoding="utf-8")
        script = (SITE_ROOT / "site.js").read_text(encoding="utf-8")
        self.assertIn("color-scheme: light;", css)
        self.assertIn("--bg: #f5f5f7;", css)
        self.assertIn('html[data-appearance="dark"]', css)
        self.assertIn(".soon {", css)
        self.assertIn(".dock-lead {", css)
        self.assertIn(".replay-hint {", css)
        self.assertIn('font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "SF Pro Display", "Segoe UI", sans-serif;', css)
        self.assertIn(".magsafe-page {", css)
        self.assertIn(".magsafe-page h1 {", css)
        self.assertIn("white-space: nowrap;", css)
        self.assertIn("@keyframes magsafe-snap", css)
        self.assertIn("@keyframes magsafe-find", css)
        self.assertIn("@keyframes magsafe-logo", css)
        self.assertIn("@keyframes magsafe-shine", css)
        self.assertIn("@keyframes magsafe-ripple", css)
        self.assertIn("prefers-reduced-motion: reduce", css)
        self.assertIn(".magsafe-stage.is-snapping .magsafe-phone", css)
        self.assertIn(".magsafe-stage.is-linked .magsafe-logo-wrap", css)
        self.assertIn("transform: translate(-50%, -50%) scale(0.92);", css)
        self.assertIn("100% { opacity: 1; transform: translate(-50%, -50%); }", css)
        self.assertIn(".magsafe-stage.is-linked .magsafe-shine", css)
        self.assertIn("--screen: #000000;", css)
        self.assertIn("--screen: #ffffff;", css)
        self.assertIn('html[data-appearance="dark"] .magsafe-logo-on-light', css)
        self.assertIn(".magsafe-stage.is-live .magsafe-ring", css)
        self.assertIn(".magsafe-stage.is-live .magsafe-wave-later", css)
        self.assertIn("--wave: #fa8514;", css)
        self.assertNotIn("prefers-color-scheme", css)
        self.assertIn('stored === "dark" ? "dark" : "light"', script)
        self.assertIn('getElementById("magsafeStage")', script)
        self.assertIn("prefers-reduced-motion: reduce", script)
        self.assertIn("playOnLoad", script)
        self.assertIn('window.addEventListener("load", playOnLoad)', script)
        self.assertIn('stage.classList.add("is-seated", "is-linked")', script)
        self.assertIn('stage.classList.add("is-live")', script)
        self.assertIn("}, 920);", script)
        self.assertIn("visit-locked", script)
        self.assertIn("playWhenVisible", script)
        self.assertIn("window.taktMagSafe", script)
        self.assertIn("window.taktDuoPairs", script)
        self.assertIn("data-duo-pair", script)
        self.assertIn("data-duo-stage", script)
        self.assertIn("data-duo-mode", script)
        self.assertIn("taktDuoViewer", script)
        self.assertIn("taktDuoViewerBoot", script)
        self.assertIn("takt-duo-mode", script)
        self.assertIn("Catch the bounce", (SITE_ROOT / "index.html").read_text(encoding="utf-8"))
        unlock = script[script.index("function unlockVisit()") : script.index("function checkSession()")]
        self.assertIn("playWhenVisible", unlock)
        lock = script[script.index("function lockVisit()") : script.index("function unlockVisit()")]
        self.assertIn("taktMagSafe.hold", lock)
        self.assertNotIn("IntersectionObserver", script)
        self.assertNotIn("prefers-color-scheme", script)
        self.assertLess(script.index("alignMagSafe"), script.index('if (!clock || !start) return;'))

    def test_canonical_host_is_takt_it_com(self) -> None:
        sitemap = (SITE_ROOT / "sitemap.xml").read_text(encoding="utf-8")
        robots = (SITE_ROOT / "robots.txt").read_text(encoding="utf-8")
        self.assertIn("https://takt-it.com/", sitemap)
        self.assertIn("https://takt-it.com/taktdock/", sitemap)
        self.assertIn("https://takt-it.com/sitemap.xml", robots)
        self.assertNotIn("takt-app.org", sitemap)
        self.assertNotIn("takt-app.org", robots)

    def test_security_headers_are_present(self) -> None:
        status, headers, _ = self.fetch("/")
        self.assertEqual(status, 200)
        self.assertIn("max-age=31536000", headers.get("strict-transport-security", ""))
        self.assertIn("includesubdomains", headers.get("strict-transport-security", "").lower())
        csp = headers.get("content-security-policy", "")
        self.assertIn("default-src 'none'", csp)
        self.assertIn("script-src 'self'", csp)
        self.assertIn("https://challenges.cloudflare.com", csp)
        self.assertIn("frame-src https://challenges.cloudflare.com", csp)
        self.assertIn("connect-src 'self' https://challenges.cloudflare.com", csp)
        self.assertIn("frame-ancestors 'none'", csp)
        self.assertIn("text/html", headers.get("content-type", ""))
        css_status, css_headers, _ = self.fetch("/styles.css")
        js_status, js_headers, _ = self.fetch("/site.js")
        self.assertEqual(css_status, 200)
        self.assertEqual(js_status, 200)
        self.assertIn("text/css", css_headers.get("content-type", ""))
        self.assertIn("javascript", js_headers.get("content-type", ""))
        locked_viewer_status, _, _ = self.fetch("/duo/main.js")
        self.assertEqual(locked_viewer_status, 403)
        locked_model_status, _, _ = self.fetch("/duo/assets/iPhone_Duo_Render.usdc")
        self.assertEqual(locked_model_status, 403)
        locked_shot_status, _, _ = self.fetch("/screens/talks-light.png")
        self.assertEqual(locked_shot_status, 403)
        viewer_status, viewer_headers, viewer = self.fetch_granted("/duo/main.js")
        self.assertEqual(viewer_status, 200)
        self.assertIn("javascript", viewer_headers.get("content-type", ""))
        self.assertGreater(len(viewer), 10000)
        model_status, model_headers, model = self.fetch_granted("/duo/assets/iPhone_Duo_Render.usdc")
        self.assertEqual(model_status, 200)
        self.assertGreater(len(model), 10000)
        self.assertIn("no-store", model_headers.get("cache-control", ""))
        shot_status, shot_headers, shot = self.fetch_granted("/screens/talks-light.png")
        self.assertEqual(shot_status, 200)
        self.assertIn("image/png", shot_headers.get("content-type", ""))
        self.assertGreater(len(shot), 1000)
        mark_status, mark_headers, mark = self.fetch("/mark/takt-mark-light.png")
        self.assertEqual(mark_status, 200)
        self.assertIn("image/png", mark_headers.get("content-type", ""))
        self.assertGreater(len(mark), 100)
        self.assertEqual(headers.get("x-content-type-options"), "nosniff")
        self.assertEqual(headers.get("x-frame-options"), "DENY")
        self.assertEqual(headers.get("referrer-policy"), "no-referrer")
        self.assertIn("microphone=()", headers.get("permissions-policy", ""))
        self.assertIn("img-src 'self'", csp)
        self.assertIn("no-store", headers.get("cache-control", ""))
        self.assertIn("max-age=60", css_headers.get("cache-control", ""))
        self.assertIn("max-age=60", js_headers.get("cache-control", ""))
        self.assertIn("no-store", shot_headers.get("cache-control", ""))
        self.assertIn("max-age=604800", mark_headers.get("cache-control", ""))
        dock_status, dock_headers, _ = self.fetch("/taktdock/")
        self.assertEqual(dock_status, 200)
        self.assertIn("max-age=31536000", dock_headers.get("strict-transport-security", ""))
        self.assertEqual(dock_headers.get("x-content-type-options"), "nosniff")
        self.assertEqual(dock_headers.get("x-frame-options"), "DENY")
        self.assertIn("default-src 'none'", dock_headers.get("content-security-policy", ""))
        self.assertIn("frame-ancestors 'none'", dock_headers.get("content-security-policy", ""))
        self.assertIn("no-store", dock_headers.get("cache-control", ""))

    def test_duo_section_uses_iphone_duo_fold_model(self) -> None:
        source = (SITE_ROOT / "duo" / "main.js").read_text(encoding="utf-8")
        ui = (SITE_ROOT / "duo" / "ui.js").read_text(encoding="utf-8")
        self.assertIn("USDLoader", source)
        self.assertIn("./assets/iPhone_Duo_Render.usdc", source)
        self.assertIn("upTUAKvMVkPOMKq", source)
        self.assertIn("UXtsBZYlaUvHoEh", source)
        self.assertIn("hhgAIoCGsHXeDPY", source)
        self.assertIn("bendStrip", source)
        self.assertIn("rotateHinge", source)
        self.assertIn("takt-duo-mode", source)
        self.assertIn("if (mode === currentMode && ready) return;", source)
        self.assertNotIn("playing = true", source)
        self.assertNotIn("MODE_ORDER", source)
        self.assertIn("/screens/duo-open.png", ui)
        self.assertIn("/screens/duo-outer.png", ui)
        self.assertIn("/screens/duo-talk.png", ui)
        self.assertNotIn("wallpaper-inner.avif", ui)
        self.assertNotIn("launcher-inner.png", ui)
        self.assertNotIn("lotus.js", source)
        self.assertNotIn(".lsd", source)
        self.assertFalse((SITE_ROOT / "duo-viewer.js").exists())
        self.assertFalse((SITE_ROOT / "duo" / "assets" / "ui").exists())
        html = (SITE_ROOT / "index.html").read_text(encoding="utf-8")
        self.assertNotIn("lotus.js", html)
        self.assertNotIn("cdn.jsdelivr.net", html)
        self.assertNotIn("unpkg.com", html)
        self.assertNotIn("importmap", html)

    def test_generated_human_photos_are_not_public(self) -> None:
        home_status, _, home = self.fetch_granted("/")
        self.assertEqual(home_status, 200)
        text = home.decode("utf-8")
        self.assertNotIn("/images/", text)
        cookie = self.grant_cookie()
        for path in (
            "/images/talk-phone-timer.jpg",
            "/images/island-glance.jpg",
            "/images/meeting-table.jpg",
        ):
            status, _, _ = self.fetch(path, cookie=cookie)
            self.assertEqual(status, 404, path)
        self.assertFalse((SITE_ROOT / "images").exists())

    def test_internal_deploy_notes_are_not_public(self) -> None:
        for path in ("/README.txt", "/CLOUDFLARE-PAGES.txt", "/_headers", "/_redirects"):
            status, _, _ = self.fetch(path)
            self.assertEqual(status, 404, path)
        self.assertFalse((SITE_ROOT / "README.txt").exists())
        self.assertFalse((SITE_ROOT / "CLOUDFLARE-PAGES.txt").exists())

    def test_aasa_keeps_json_content_type_and_security_headers(self) -> None:
        status, headers, _ = self.fetch(AASA_PATH)
        self.assertEqual(status, 200)
        self.assertIn("application/json", headers.get("content-type", ""))
        self.assertEqual(headers.get("x-content-type-options"), "nosniff")
        self.assertIn("frame-ancestors 'none'", headers.get("content-security-policy", ""))

    def test_turnstile_config_is_public_and_secret_stays_off_the_site(self) -> None:
        status, headers, body = self.fetch("/api/turnstile/config")
        self.assertEqual(status, 200)
        self.assertIn("application/json", headers.get("content-type", ""))
        self.assertIn("no-store", headers.get("cache-control", ""))
        payload = json.loads(body.decode("utf-8"))
        self.assertTrue(payload["ok"])
        self.assertTrue(payload["sitekey"])
        self.assertEqual(payload["tokenTtlSeconds"], 300)
        self.assertEqual(payload["grantTtlSeconds"], 300)
        self.assertEqual(payload["idleTtlSeconds"], 300)
        self.assertEqual(payload["appearance"], "always")
        public_files = [
            SITE_ROOT / "index.html",
            SITE_ROOT / "site.js",
            SITE_ROOT / "challenge.html",
            SITE_ROOT / "privacy" / "index.html",
            SITE_ROOT / "taktdock" / "index.html",
            SITE_ROOT / "import" / "index.html",
        ]
        for path in public_files:
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("TURNSTILE_SECRET", text)
            self.assertNotIn("1x0000000000000000000000000000000AA", text)
        worker = (SITE_ROOT.parent / "workers" / "site.js").read_text(encoding="utf-8")
        self.assertIn("TURNSTILE_SECRET", worker)
        self.assertIn("siteverify", worker)
        self.assertNotIn("1x0000000000000000000000000000000AA", worker)

    def test_timed_demo_start_requires_a_fresh_turnstile_token(self) -> None:
        reset_used_tokens()
        missing_status, _, missing = self.post_json("/api/demo/start", {})
        self.assertEqual(missing_status, 403)
        self.assertEqual(missing["error"], "missing-token")

        bad_status, _, bad = self.post_json("/api/demo/start", {"token": "forged-token"})
        self.assertEqual(bad_status, 403)
        self.assertEqual(bad["error"], "verification-failed")

        expired_status, _, expired = self.post_json("/api/demo/start", {"token": "local-expired:1"})
        self.assertEqual(expired_status, 403)
        self.assertEqual(expired["error"], "expired")

        ok_status, ok_headers, granted = self.post_json("/api/demo/start", {"token": "local-pass:once"})
        self.assertEqual(ok_status, 200)
        self.assertTrue(granted["ok"])
        self.assertEqual(granted["grantTtlSeconds"], 300)
        self.assertEqual(granted["idleTtlSeconds"], 300)
        self.assertGreater(granted["expiresAt"], 0)
        self.assertIn("no-store", ok_headers.get("cache-control", ""))

        replay_status, _, replay = self.post_json("/api/demo/start", {"token": "local-pass:once"})
        self.assertEqual(replay_status, 403)
        self.assertEqual(replay["error"], "expired-or-duplicate")

        dummy_status, _, dummy = self.post_json("/api/demo/start", {"token": DUMMY_TOKEN})
        self.assertEqual(dummy_status, 200)
        self.assertTrue(dummy["ok"])

        home = (SITE_ROOT / "site.js").read_text(encoding="utf-8")
        self.assertIn("/api/demo/start", home)
        self.assertIn("The check expired. Confirm this visit again.", home)
        self.assertIn("The check did not pass. Try again.", home)
        self.assertIn("This visit went idle. Confirm this visit again.", home)
        self.assertIn("idleTtlSeconds", home)
        self.assertIn('appearance: "always"', home)
        self.assertNotIn("interaction-only", home)
        self.assertIn("/api/turnstile/verify", home)
        self.assertIn("/api/turnstile/session", home)
        self.assertIn("prepareTurnstile();", home)
        self.assertIn("data-visit-challenge", home)
        self.assertIn("location.reload();", home)
        self.assertTrue(home.rstrip().endswith("render();\n})();") or "  render();\n})();" in home)

    def test_demo_start_is_rate_limited(self) -> None:
        last_status = 0
        last_body: dict = {}
        last_headers: dict[str, str] = {}
        for index in range(START_RATE_LIMIT):
            last_status, last_headers, last_body = self.post_json(
                "/api/demo/start",
                {"token": DUMMY_TOKEN},
            )
            self.assertEqual(last_status, 200, index)
            self.assertTrue(last_body["ok"])
        limited_status, limited_headers, limited = self.post_json(
            "/api/demo/start",
            {"token": DUMMY_TOKEN},
        )
        self.assertEqual(limited_status, 429)
        self.assertEqual(limited["error"], "rate-limited")
        self.assertEqual(limited_headers.get("retry-after"), "60")
        self.assertIn("no-store", limited_headers.get("cache-control", ""))

    def test_every_visit_loads_a_visible_turnstile_check(self) -> None:
        script = (SITE_ROOT / "site.js").read_text(encoding="utf-8")
        self.assertIn("watchIdle", script)
        self.assertIn("rapidRetry", script)
        self.assertIn("failedStarts >= FAIL_LIMIT", script)
        self.assertIn('appearance: "always"', script)
        self.assertNotIn("interaction-only", script)
        self.assertIn("lockVisit();", script)
        self.assertIn("checkSession()", script)
        self.assertIn("if (!verified) prepareTurnstile();", script)
        self.assertIn("if (visitChallengePage())", script)
        self.assertLess(script.index("alignMagSafe"), script.index("if (visitChallengePage())"))
        self.assertLess(script.index("if (!verified) prepareTurnstile();"), script.index('if (!clock || !start) return;'))
        for relative in (
            "index.html",
            "import/index.html",
            "404.html",
            "challenge.html",
        ):
            page = (SITE_ROOT / relative).read_text(encoding="utf-8")
            self.assertIn('id="visitGate"', page, relative)
            self.assertIn('id="turnstileWidget"', page, relative)
        privacy_page = (SITE_ROOT / "privacy" / "index.html").read_text(encoding="utf-8")
        self.assertNotIn('id="visitGate"', privacy_page)
        self.assertNotIn('id="turnstileWidget"', privacy_page)
        self.assertIn('data-privacy-public="true"', privacy_page)
        worker = (SITE_ROOT.parent / "workers" / "site.js").read_text(encoding="utf-8")
        self.assertIn("START_RATE_LIMIT", worker)
        self.assertIn("idleTtlSeconds", worker)
        self.assertIn("rate-limited", worker)
        self.assertIn('url.pathname === "/_headers"', worker)
        self.assertIn("/api/turnstile/verify", worker)
        self.assertIn("/api/turnstile/session", worker)
        self.assertIn("grantCookieValid", worker)
        self.assertIn("verification-unavailable", worker)
        self.assertIn('appearance: "always"', worker)
        self.assertIn("challengeResponse", worker)
        self.assertIn("serveSite", worker)
        self.assertIn("lockedAssetResponse", worker)
        self.assertIn('"/taktdock/"', worker)
        self.assertIn('"/magsafe/"', worker)
        self.assertIn('"/privacy/"', worker)
        self.assertIn("withSiteHeaders", worker)
        self.assertIn("Content-Security-Policy", worker)
        self.assertIn("openAssetResponse", worker)
        magsafe_page = (SITE_ROOT / "taktdock" / "index.html").read_text(encoding="utf-8")
        self.assertNotIn('id="visitGate"', magsafe_page)
        self.assertNotIn('id="turnstileWidget"', magsafe_page)
        self.assertNotIn("1x00000000000000000000AA", worker)

    def test_fresh_visit_is_unverified_until_turnstile_passes(self) -> None:
        session_status, _, session = self.fetch("/api/turnstile/session")
        self.assertEqual(session_status, 200)
        payload = json.loads(session.decode("utf-8"))
        self.assertTrue(payload["ok"])
        self.assertFalse(payload["verified"])

        missing_status, _, missing = self.post_json("/api/turnstile/verify", {})
        self.assertEqual(missing_status, 403)
        self.assertEqual(missing["error"], "missing-token")

        bad_status, _, bad = self.post_json("/api/turnstile/verify", {"token": "forged-token"})
        self.assertEqual(bad_status, 403)
        self.assertEqual(bad["error"], "verification-failed")

        ok_status, ok_headers, granted = self.post_json("/api/turnstile/verify", {"token": DUMMY_TOKEN})
        self.assertEqual(ok_status, 200)
        self.assertTrue(granted["ok"])
        self.assertTrue(granted["verified"])
        cookie = ok_headers.get("set-cookie", "")
        self.assertIn("takt_visit=", cookie)
        self.assertIn("HttpOnly", cookie)
        self.assertIn("SameSite=Lax", cookie)

        conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request("GET", "/api/turnstile/session", headers={"Cookie": cookie.split(";", 1)[0]})
        response = conn.getresponse()
        verified = json.loads(response.read().decode("utf-8"))
        self.assertEqual(response.status, 200)
        self.assertTrue(verified["verified"])
        conn.close()

        start_conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
        start_conn.request(
            "POST",
            "/api/demo/start",
            body=b"{}",
            headers={"Content-Type": "application/json", "Cookie": cookie.split(";", 1)[0]},
        )
        start_response = start_conn.getresponse()
        started = json.loads(start_response.read().decode("utf-8"))
        self.assertEqual(start_response.status, 200)
        self.assertTrue(started["ok"])
        start_conn.close()

    def test_unverified_visit_cannot_read_the_site(self) -> None:
        magsafe_status, magsafe_headers, magsafe_body = self.fetch("/taktdock/")
        magsafe_text = magsafe_body.decode("utf-8")
        self.assertEqual(magsafe_status, 200)
        self.assertIn("Coming soon for iPhone. We're still waiting to hold the hardware.", magsafe_text)
        self.assertNotIn("Confirm this visit", magsafe_text)
        self.assertNotIn('id="turnstileWidget"', magsafe_text)
        self.assertIn("no-store", magsafe_headers.get("cache-control", ""))

        privacy_status, privacy_headers, privacy_body = self.fetch("/privacy/")
        privacy_text = privacy_body.decode("utf-8")
        self.assertEqual(privacy_status, 200)
        self.assertIn("text/html", privacy_headers.get("content-type", ""))
        self.assertIn("no-store", privacy_headers.get("cache-control", ""))
        self.assertIn("The meeting stays on the iPhone unless you turn on cloud sync.", privacy_text)
        self.assertNotIn("Confirm this visit", privacy_text)
        self.assertNotIn('id="turnstileWidget"', privacy_text)
        self.assertNotIn('data-visit-challenge="true"', privacy_text)

        conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request("GET", "/privacy")
        response = conn.getresponse()
        self.assertEqual(response.status, 308)
        self.assertEqual(response.getheader("Location"), "/privacy/")
        conn.close()

        for path in ("/", "/import/", "/missing-page"):
            status, headers, body = self.fetch(path)
            text = body.decode("utf-8")
            self.assertEqual(status, 200, path)
            self.assertIn("text/html", headers.get("content-type", ""))
            self.assertIn("no-store", headers.get("cache-control", ""))
            self.assertIn('data-visit-challenge="true"', text)
            self.assertIn("Confirm this visit", text)
            self.assertIn('id="turnstileWidget"', text)
            self.assertNotIn("Keep the time. Hear the room.", text)
            self.assertNotIn("Coming soon for iPhone. We're still waiting to hold the hardware.", text)
            self.assertNotIn("The meeting stays on the iPhone unless you turn on cloud sync.", text)
            self.assertNotIn("This link opens in Takt.", text)

        locked_status, locked_headers, locked = self.fetch("/screens/talks-light.png")
        self.assertEqual(locked_status, 403)
        self.assertIn("no-store", locked_headers.get("cache-control", ""))
        self.assertEqual(locked, b"Confirm this visit")

        import_status, _, _ = self.fetch("/import.js")
        self.assertEqual(import_status, 403)
        robots_status, _, _ = self.fetch("/robots.txt")
        self.assertEqual(robots_status, 403)

        css_status, _, _ = self.fetch("/styles.css")
        js_status, _, _ = self.fetch("/site.js")
        mark_status, _, _ = self.fetch("/mark/takt-mark-light.png")
        self.assertEqual(css_status, 200)
        self.assertEqual(js_status, 200)
        self.assertEqual(mark_status, 200)

        cookie = self.grant_cookie()
        home_status, home_headers, home = self.fetch("/", cookie=cookie)
        self.assertEqual(home_status, 200)
        self.assertIn("Keep the time. Hear the room.", home.decode("utf-8"))
        self.assertIn("no-store", home_headers.get("cache-control", ""))
        magsafe_status, _, magsafe = self.fetch("/taktdock/", cookie=cookie)
        self.assertEqual(magsafe_status, 200)
        self.assertIn("Coming soon for iPhone. We're still waiting to hold the hardware.", magsafe.decode("utf-8"))
        shot_status, _, shot = self.fetch("/screens/talks-light.png", cookie=cookie)
        self.assertEqual(shot_status, 200)
        self.assertGreater(len(shot), 1000)

        forged_status, _, forged = self.fetch("/", cookie="takt_visit=1.forged")
        self.assertEqual(forged_status, 200)
        self.assertIn('data-visit-challenge="true"', forged.decode("utf-8"))
        self.assertNotIn("Keep the time. Hear the room.", forged.decode("utf-8"))


if __name__ == "__main__":
    unittest.main()
