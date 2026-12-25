"""Turnstile verification helpers for the local takt-it.com server.

Production verification lives in the Cloudflare Worker. Local runs use
Cloudflare dummy keys unless TURNSTILE_SECRET is set in the environment.
The secret is never read from the public site files.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import os
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime
from typing import Any

DUMMY_PASS_SITEKEY = "1x00000000000000000000AA"
DUMMY_PASS_SECRET = "1x0000000000000000000000000000000AA"
DUMMY_FAIL_SECRET = "2x0000000000000000000000000000000AA"
DUMMY_DUPLICATE_SECRET = "3x0000000000000000000000000000000AA"
DUMMY_TOKEN = "XXXX.DUMMY.TOKEN.XXXX"
TOKEN_TTL_SECONDS = 300
GRANT_TTL_SECONDS = 300
IDLE_TTL_SECONDS = 300
GRANT_COOKIE = "takt_visit"
RATE_WINDOW_SECONDS = 60
START_RATE_LIMIT = 12
VERIFY_RATE_LIMIT = 12
CONFIG_RATE_LIMIT = 40
SITEVERIFY_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify"

_used_tokens: dict[str, float] = {}
_used_lock = threading.Lock()
_rate_hits: dict[str, list[float]] = {}
_rate_lock = threading.Lock()


def public_sitekey() -> str:
    return os.environ.get("TURNSTILE_SITEKEY", DUMMY_PASS_SITEKEY).strip() or DUMMY_PASS_SITEKEY


def secret_key() -> str:
    return os.environ.get("TURNSTILE_SECRET", DUMMY_PASS_SECRET).strip() or DUMMY_PASS_SECRET


def reset_used_tokens() -> None:
    with _used_lock:
        _used_tokens.clear()


def reset_rate_limits() -> None:
    with _rate_lock:
        _rate_hits.clear()


def rate_limited(kind: str, ip: str, limit: int) -> bool:
    now = time.time()
    key = f"{kind}:{ip or 'unknown'}"
    with _rate_lock:
        hits = [stamp for stamp in _rate_hits.get(key, []) if now - stamp < RATE_WINDOW_SECONDS]
        if len(hits) >= limit:
            _rate_hits[key] = hits
            return True
        hits.append(now)
        _rate_hits[key] = hits
        return False


def _purge_used(now: float) -> None:
    expired = [token for token, seen_at in _used_tokens.items() if now - seen_at > TOKEN_TTL_SECONDS]
    for token in expired:
        _used_tokens.pop(token, None)


def _mark_used(token: str) -> bool:
    now = time.time()
    with _used_lock:
        _purge_used(now)
        if token in _used_tokens:
            return True
        _used_tokens[token] = now
        return False


def _challenge_expired(challenge_ts: str | None) -> bool:
    if not challenge_ts:
        return True
    try:
        issued = datetime.fromisoformat(challenge_ts.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return True
    age = time.time() - issued
    return age > TOKEN_TTL_SECONDS or age < -60


def _siteverify(secret: str, token: str, remoteip: str | None) -> dict[str, Any]:
    payload = {"secret": secret, "response": token}
    if remoteip:
        payload["remoteip"] = remoteip
    data = urllib.parse.urlencode(payload).encode("utf-8")
    request = urllib.request.Request(
        SITEVERIFY_URL,
        data=data,
        method="POST",
        headers={"Content-Type": "application/x-www-form-urlencoded"},
    )
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            return json.loads(response.read().decode("utf-8"))
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError):
        return {"success": False, "error-codes": ["internal-error"]}


def verify_token(token: str, remoteip: str | None = None) -> tuple[bool, str, int]:
    cleaned = (token or "").strip()
    if not cleaned:
        return False, "missing-token", 403
    if len(cleaned) > 2048:
        return False, "invalid-token", 403

    secret = secret_key()
    if secret == DUMMY_FAIL_SECRET:
        return False, "verification-failed", 403
    if secret == DUMMY_DUPLICATE_SECRET:
        return False, "expired-or-duplicate", 403

    if secret == DUMMY_PASS_SECRET:
        if cleaned.startswith("local-expired:"):
            return False, "expired", 403
        if cleaned != DUMMY_TOKEN and not cleaned.startswith("local-pass:"):
            return False, "verification-failed", 403
        # Dummy widget tokens are not unique, so local replay checks apply to
        # distinct test tokens. Production Worker verification still rejects
        # reused Turnstile tokens.
        if cleaned != DUMMY_TOKEN and _mark_used(cleaned):
            return False, "expired-or-duplicate", 403
        return True, "ok", 200

    outcome = _siteverify(secret, cleaned, remoteip)
    codes = outcome.get("error-codes") or []
    if not outcome.get("success"):
        if "timeout-or-duplicate" in codes:
            return False, "expired-or-duplicate", 403
        if "internal-error" in codes:
            return False, "verification-unavailable", 503
        return False, "verification-failed", 403
    if _challenge_expired(outcome.get("challenge_ts")):
        return False, "expired", 403
    hostname = str(outcome.get("hostname") or "").lower()
    if hostname not in {"takt-it.com", "www.takt-it.com"}:
        return False, "hostname-mismatch", 403
    if _mark_used(cleaned):
        return False, "expired-or-duplicate", 403
    return True, "ok", 200


def config_payload() -> dict[str, Any]:
    return {
        "ok": True,
        "sitekey": public_sitekey(),
        "mode": "managed",
        "appearance": "always",
        "tokenTtlSeconds": TOKEN_TTL_SECONDS,
        "grantTtlSeconds": GRANT_TTL_SECONDS,
        "idleTtlSeconds": IDLE_TTL_SECONDS,
    }


def grant_payload() -> dict[str, Any]:
    expires_at = int((time.time() + GRANT_TTL_SECONDS) * 1000)
    return {
        "ok": True,
        "verified": True,
        "grantTtlSeconds": GRANT_TTL_SECONDS,
        "idleTtlSeconds": IDLE_TTL_SECONDS,
        "expiresAt": expires_at,
    }


def _grant_key() -> bytes:
    return secret_key().encode("utf-8")


def issue_grant_cookie(secure: bool = False) -> tuple[str, dict[str, Any]]:
    payload = grant_payload()
    expires_at = int(payload["expiresAt"])
    signature = hmac.new(_grant_key(), str(expires_at).encode("utf-8"), hashlib.sha256).hexdigest()
    cookie = (
        f"{GRANT_COOKIE}={expires_at}.{signature}; Path=/; HttpOnly; SameSite=Lax; "
        f"Max-Age={GRANT_TTL_SECONDS}"
    )
    if secure:
        cookie += "; Secure"
    return cookie, payload


def read_grant_cookie(header: str | None) -> bool:
    if not header:
        return False
    token = ""
    for part in header.split(";"):
        name, _, value = part.strip().partition("=")
        if name == GRANT_COOKIE:
            token = value.strip()
            break
    if not token or "." not in token:
        return False
    expires_raw, signature = token.split(".", 1)
    try:
        expires_at = int(expires_raw)
    except ValueError:
        return False
    if expires_at <= int(time.time() * 1000):
        return False
    expected = hmac.new(_grant_key(), str(expires_at).encode("utf-8"), hashlib.sha256).hexdigest()
    return hmac.compare_digest(signature, expected)


def session_payload(verified: bool) -> dict[str, Any]:
    return {
        "ok": True,
        "verified": verified,
        "grantTtlSeconds": GRANT_TTL_SECONDS,
        "idleTtlSeconds": IDLE_TTL_SECONDS,
    }
