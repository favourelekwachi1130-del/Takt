#!/usr/bin/env python3
"""Serve the takt-app.org site locally.

    python3 scripts/serve_takt_web.py
    python3 scripts/serve_takt_web.py --port 8080

Serves WebHostingTemplate/ with directory indexes, Apple's AASA content type,
and the same /import and /privacy trailing-slash redirects used on Cloudflare.
"""

from __future__ import annotations

import argparse
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote, urlparse

REPO_ROOT = Path(__file__).resolve().parent.parent
SITE_ROOT = REPO_ROOT / "WebHostingTemplate"
AASA_PATH = "/.well-known/apple-app-site-association"
SLASH_REDIRECTS = {"/import": "/import/", "/privacy": "/privacy/"}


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
        if path != "/" and not path.endswith("/") and (SITE_ROOT / path.lstrip("/")).is_dir():
            location = path + "/"
            if parsed.query:
                location = f"{location}?{parsed.query}"
            self.send_response(308)
            self.send_header("Location", location)
            self.end_headers()
            return
        super().do_GET()

    def do_HEAD(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        path = unquote(parsed.path)
        if path == AASA_PATH:
            self._send_aasa(body=False)
            return
        super().do_HEAD()

    def _send_aasa(self, body: bool = True) -> None:
        payload = (SITE_ROOT / ".well-known" / "apple-app-site-association").read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "public, max-age=3600")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if body:
            self.wfile.write(payload)

    def send_error(self, code: int, message: str | None = None, explain: str | None = None) -> None:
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
