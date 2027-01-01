#!/usr/bin/env python3
"""Serve the takt-it.com site locally.

    python3 scripts/serve_takt_web.py
    python3 scripts/serve_takt_web.py --port 8080

Serves WebHostingTemplate/ with directory indexes, Apple's AASA content type,
the same /import and /privacy trailing-slash redirects used on Cloudflare,
and the security headers from WebHostingTemplate/_headers.

Turnstile checks for every visit are verified here. Pages and protected
assets stay closed until the API issues a grant. Local runs use Cloudflare
dummy keys unless TURNSTILE_SITEKEY and TURNSTILE_SECRET are set.
"""

from __future__ import annotations

import argparse
import json
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlparse

from turnstile_gate import (
    CONFIG_RATE_LIMIT,
    RATE_WINDOW_SECONDS,
    START_RATE_LIMIT,
    VERIFY_RATE_LIMIT,
    config_payload,
    issue_grant_cookie,
    rate_limited,
    read_grant_cookie,
    session_payload,
    verify_token,
)

REPO_ROOT = Path(__file__).resolve().parent.parent
SITE_ROOT = REPO_ROOT / "WebHostingTemplate"
AASA_PATH = "/.well-known/apple-app-site-association"
SLASH_REDIRECTS = {
    "/import": "/import/",
    "/privacy": "/privacy/",
    "/taktdock": "/taktdock/",
    "/magsafe": "/taktdock/",
    "/magsafe/": "/taktdock/",
}
INTERNAL_NAMES = {"_headers", "_redirects"}
API_CONFIG_PATH = "/api/turnstile/config"
API_SESSION_PATH = "/api/turnstile/session"
API_VERIFY_PATH = "/api/turnstile/verify"
API_START_PATH = "/api/demo/start"
CHALLENGE_PATH = "/challenge.html"
OPEN_PATHS = {
    "/styles.css",
    "/site.js",
    "/favicon.svg",
    "/mark/takt-mark-light.png",
    "/mark/takt-mark-dark.png",
    "/taktdock/",
    "/privacy/",
}


def parse_headers_file(path: Path) -> list[tuple[str, list[tuple[str, str]]]]:
    rules: list[tuple[str, list[tuple[str, str]]]] = []
    current_pattern: str | None = None
    current_headers: list[tuple[str, str]] = []

    def flush() -> None:
        nonlocal current_pattern, current_headers
        if current_pattern is not None:
            rules.append((current_pattern, current_headers))
        current_pattern = None
        current_headers = []

    for raw in path.read_text(encoding="utf-8").splitlines():
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        if raw[0] not in " \t":
            flush()
            current_pattern = raw.strip()
            continue
        if current_pattern is None or ":" not in raw:
            continue
        name, value = raw.split(":", 1)
        current_headers.append((name.strip(), value.strip()))
    flush()
    return rules


HEADER_RULES = parse_headers_file(SITE_ROOT / "_headers") if (SITE_ROOT / "_headers").is_file() else []


def headers_for(path: str) -> list[tuple[str, str]]:
    applied: dict[str, str] = {}
    for pattern, pairs in HEADER_RULES:
        matches = pattern == "/*" or pattern == path
        if pattern.startswith("/*."):
            matches = path.endswith(pattern[2:])
        elif pattern.endswith("/*"):
            matches = path.startswith(pattern[:-1])
        if matches:
            for name, value in pairs:
                applied[name] = value
    return list(applied.items())


class TaktSiteHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(SITE_ROOT), **kwargs)

    def do_GET(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        path = unquote(parsed.path)
        if path in SLASH_REDIRECTS:
            location = SLASH_REDIRECTS[path]
            if parsed.query:
                location = f"{location}?{parsed.query}"
            self.send_response(308)
            self.send_header("Location", location)
            self.end_headers()
            return
        if path == AASA_PATH:
            self._send_aasa()
            return
        if Path(path).name in INTERNAL_NAMES:
            self.send_error(404)
            return
        if path == API_CONFIG_PATH:
            self._send_config()
            return
        if path == API_SESSION_PATH:
            self._send_session()
            return
        if path.startswith("/api/"):
            self._send_json(404, {"ok": False, "error": "not-found"})
            return
        if path != "/" and not path.endswith("/") and (SITE_ROOT / path.lstrip("/")).is_dir():
            location = path + "/"
            if parsed.query:
                location = f"{location}?{parsed.query}"
            self.send_response(308)
            self.send_header("Location", location)
            self.end_headers()
            return
        if self._serve_visit_gate(path):
            return
        super().do_GET()

    def do_POST(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        path = unquote(parsed.path)
        if path == API_VERIFY_PATH:
            self._handle_verify()
            return
        if path != API_START_PATH:
            self._send_json(404, {"ok": False, "error": "not-found"})
            return
        if rate_limited("start", self.client_address[0], START_RATE_LIMIT):
            self._send_json(
                429,
                {"ok": False, "error": "rate-limited"},
                extra_headers={"Retry-After": str(RATE_WINDOW_SECONDS)},
            )
            return
        if read_grant_cookie(self.headers.get("Cookie")):
            cookie, payload = issue_grant_cookie()
            self._send_json(200, payload, extra_headers={"Set-Cookie": cookie})
            return
        length = int(self.headers.get("Content-Length") or "0")
        raw = self.rfile.read(length) if length > 0 else b""
        token = self._token_from_body(raw)
        ok, error, status = verify_token(token, self.client_address[0])
        if not ok:
            self._send_json(status, {"ok": False, "error": error})
            return
        cookie, payload = issue_grant_cookie()
        self._send_json(200, payload, extra_headers={"Set-Cookie": cookie})

    def do_HEAD(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        path = unquote(parsed.path)
        if path == AASA_PATH:
            self._send_aasa(body=False)
            return
        if Path(path).name in INTERNAL_NAMES:
            self.send_error(404)
            return
        if path == API_CONFIG_PATH:
            self._send_config()
            return
        if path == API_SESSION_PATH:
            self._send_session()
            return
        if path.startswith("/api/"):
            self._send_json(404, {"ok": False, "error": "not-found"})
            return
        if path != "/" and not path.endswith("/") and (SITE_ROOT / path.lstrip("/")).is_dir():
            location = path + "/"
            if parsed.query:
                location = f"{location}?{parsed.query}"
            self.send_response(308)
            self.send_header("Location", location)
            self.end_headers()
            return
        if self._serve_visit_gate(path, body=False):
            return
        super().do_HEAD()

    def end_headers(self) -> None:
        parsed = urlparse(self.path)
        path = unquote(parsed.path)
        if path != AASA_PATH:
            self._send_security_headers(path)
        super().end_headers()

    def _send_security_headers(self, path: str) -> None:
        for name, value in headers_for(path):
            if name.lower() == "content-type":
                continue
            self.send_header(name, value)

    def _token_from_body(self, raw: bytes) -> str:
        content_type = (self.headers.get("Content-Type") or "").split(";")[0].strip().lower()
        if content_type == "application/json":
            try:
                payload = json.loads(raw.decode("utf-8") or "{}")
            except (UnicodeDecodeError, json.JSONDecodeError):
                return ""
            token = payload.get("token") if isinstance(payload, dict) else ""
            return token.strip() if isinstance(token, str) else ""
        try:
            fields = parse_qs(raw.decode("utf-8"), keep_blank_values=True)
        except UnicodeDecodeError:
            return ""
        values = fields.get("token") or fields.get("cf-turnstile-response") or [""]
        return values[0].strip()

    def _send_config(self) -> None:
        if rate_limited("config", self.client_address[0], CONFIG_RATE_LIMIT):
            self._send_json(
                429,
                {"ok": False, "error": "rate-limited"},
                extra_headers={"Retry-After": str(RATE_WINDOW_SECONDS)},
            )
            return
        self._send_json(200, config_payload())

    def _send_session(self) -> None:
        if rate_limited("config", self.client_address[0], CONFIG_RATE_LIMIT):
            self._send_json(
                429,
                {"ok": False, "error": "rate-limited"},
                extra_headers={"Retry-After": str(RATE_WINDOW_SECONDS)},
            )
            return
        self._send_json(200, session_payload(read_grant_cookie(self.headers.get("Cookie"))))

    def _handle_verify(self) -> None:
        if rate_limited("verify", self.client_address[0], VERIFY_RATE_LIMIT):
            self._send_json(
                429,
                {"ok": False, "error": "rate-limited"},
                extra_headers={"Retry-After": str(RATE_WINDOW_SECONDS)},
            )
            return
        length = int(self.headers.get("Content-Length") or "0")
        raw = self.rfile.read(length) if length > 0 else b""
        token = self._token_from_body(raw)
        ok, error, status = verify_token(token, self.client_address[0])
        if not ok:
            self._send_json(status, {"ok": False, "error": error})
            return
        cookie, payload = issue_grant_cookie()
        self._send_json(200, payload, extra_headers={"Set-Cookie": cookie})

    def _send_json(self, status: int, payload: dict, extra_headers: dict[str, str] | None = None) -> None:
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        for name, value in (extra_headers or {}).items():
            self.send_header(name, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _visit_granted(self) -> bool:
        return read_grant_cookie(self.headers.get("Cookie"))

    def _is_document_path(self, path: str) -> bool:
        if path == "/" or path.endswith("/") or path.endswith(".html"):
            return True
        name = Path(path).name
        if "." not in name:
            return True
        accept = self.headers.get("Accept") or ""
        return "text/html" in accept

    def _send_challenge(self, body: bool = True) -> None:
        payload = (SITE_ROOT / "challenge.html").read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Vary", "Cookie")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if body and self.command != "HEAD":
            self.wfile.write(payload)

    def _send_locked(self) -> None:
        payload = b"Confirm this visit"
        self.send_response(403)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Vary", "Cookie")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(payload)

    def _serve_visit_gate(self, path: str, body: bool = True) -> bool:
        if path in OPEN_PATHS:
            return False
        if self._visit_granted():
            if path == CHALLENGE_PATH:
                self.send_response(302)
                self.send_header("Location", "/")
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                return True
            return False
        if path == CHALLENGE_PATH or self._is_document_path(path):
            self._send_challenge(body=body)
            return True
        target = SITE_ROOT / path.lstrip("/")
        if not target.is_file():
            return False
        self._send_locked()
        return True

    def _send_aasa(self, body: bool = True) -> None:
        payload = (SITE_ROOT / ".well-known" / "apple-app-site-association").read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self._send_security_headers(AASA_PATH)
        self.end_headers()
        if body:
            self.wfile.write(payload)

    def send_error(self, code: int, message: str | None = None, explain: str | None = None) -> None:
        path = unquote(urlparse(self.path).path)
        if (
            code == 404
            and Path(path).name not in INTERNAL_NAMES
            and not self._visit_granted()
            and self._is_document_path(path)
        ):
            self._send_challenge()
            return
        if code == 404:
            page = SITE_ROOT / "404.html"
            if page.exists():
                payload = page.read_bytes()
                self.send_response(404)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(payload)
                return
        super().send_error(code, message, explain)

    def log_message(self, format: str, *args) -> None:
        sys_stderr = __import__("sys").stderr
        sys_stderr.write("%s - %s\n" % (self.address_string(), format % args))


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    if not SITE_ROOT.is_dir():
        raise SystemExit(f"site folder missing: {SITE_ROOT}")
    server = ThreadingHTTPServer((args.host, args.port), TaktSiteHandler)
    print(f"Takt site: http://{args.host}:{args.port}/")
    print(f"AASA:      http://{args.host}:{args.port}{AASA_PATH}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")
        server.server_close()


if __name__ == "__main__":
    main()
