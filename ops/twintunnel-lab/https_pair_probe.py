#!/usr/bin/env python3
"""Bounded authenticated HTTPS echo diagnostic; not a VPN or arbitrary proxy."""
import argparse
import hashlib
import hmac
import os
from pathlib import Path
import re
import secrets
import stat
import time
from http.server import HTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlsplit
from urllib.request import Request, build_opener, HTTPRedirectHandler
from urllib.error import HTTPError

PATH = "/__tp_https_lab_v1"
LIMIT = 262144
PORT = 37986
TOKEN_PATH = Path("/root/tp-https-lab.token")

def token_read():
    fd = os.open(TOKEN_PATH, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd, "r") as f:
        s = os.fstat(f.fileno())
        if not stat.S_ISREG(s.st_mode) or s.st_uid != os.geteuid() or s.st_mode & 0o077:
            raise RuntimeError("unsafe token file")
        token = f.read(256).strip()
    if not re.fullmatch(r"[a-f0-9]{64}", token):
        raise RuntimeError("invalid token")
    return token

def token_create():
    fd = os.open(TOKEN_PATH, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(secrets.token_hex(32) + "\n")

def handler_for(token):
    class Handler(BaseHTTPRequestHandler):
        def setup(self):
            super().setup()
            self.connection.settimeout(8)
        def log_message(self, *_):
            pass
        def reject(self, code):
            self.send_response(code)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", "0")
            self.end_headers()
        def do_POST(self):
            if self.path != PATH:
                return self.reject(404)
            if not hmac.compare_digest(self.headers.get("Authorization", ""), "Bearer " + token):
                return self.reject(403)
            if self.headers.get("Transfer-Encoding"):
                return self.reject(400)
            length = self.headers.get("Content-Length", "")
            if not length.isdecimal() or len(length) > 6 or not 1 <= int(length) <= LIMIT:
                return self.reject(413)
            try:
                started = time.monotonic()
                mode = self.headers.get("X-TP-Lab-Mode", "echo")
                if mode not in ("echo", "upload", "download"):
                    return self.reject(400)
                if mode == "download" and int(length) > 6:
                    return self.reject(400)
                body = self.rfile.read(int(length))
                if len(body) != int(length):
                    return self.reject(400)
                if mode == "upload":
                    body = hashlib.sha256(body).digest()
                elif mode == "download":
                    if not body.isdigit() or not 1 <= int(body) <= LIMIT:
                        return self.reject(400)
                    body = os.urandom(int(body))
                self.send_response(200)
                self.send_header("X-TP-Lab-Mode", mode)
                self.send_header("X-TP-Lab-Origin-Ms", str(round((time.monotonic() - started) * 1000, 3)))
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Cache-Control", "no-store, private")
                self.send_header("X-Content-Type-Options", "nosniff")
                self.send_header("X-TP-Lab-SHA256", hashlib.sha256(body).hexdigest())
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            except (TimeoutError, OSError):
                return
    return Handler

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

def serve():
    with HTTPServer(("127.0.0.1", PORT), handler_for(token_read())) as server:
        print("LAB_READY loopback only port=" + str(PORT), flush=True)
        server.serve_forever()

def run_probe(url, rounds):
    u = urlsplit(url)
    if u.scheme != "https" or not u.hostname or u.username or u.password or u.path != PATH or u.query or u.fragment:
        raise ValueError("use a trusted HTTPS domain and exact lab path")
    token = token_read()
    opener = build_opener(NoRedirect())
    ok = total = 0
    for _ in range(rounds):
        for size in (1024, 16384, 65536, LIMIT):
            total += 1
            body = os.urandom(size)
            start = time.monotonic()
            try:
                req = Request(url, data=body, method="POST", headers={
                    "Authorization": "Bearer " + token,
                    "Content-Type": "application/octet-stream",
                    "Cache-Control": "no-store",
                })
                with opener.open(req, timeout=15) as r:
                    received = r.read(size + 1)
                    verified = (r.status == 200 and received == body and
                                r.headers.get("X-TP-Lab-SHA256") == hashlib.sha256(body).hexdigest())
                ok += verified
                print(f"BYTES={size} VERIFIED={int(verified)} TIME={time.monotonic()-start:.3f}", flush=True)
            except HTTPError as exc:
                print(f"BYTES={size} HTTP={exc.code} VERIFIED=0", flush=True)
            except (OSError, ValueError) as exc:
                print(f"BYTES={size} ERROR={type(exc).__name__} VERIFIED=0", flush=True)
            time.sleep(0.5)
    print(f"SUCCESS={ok}/{total}", flush=True)
    return 0 if ok == total else 1


class RetryableProbeError(Exception):
    pass


def adaptive_transfer(body, exchange, emit=print, initial_size=16384, pause=time.sleep):
    """Bounded synthetic echo test. Never forwards real user traffic."""
    sizes = (4096, 8192, 16384, 32768, 65536)
    if initial_size not in sizes or not 1 <= len(body) <= LIMIT:
        raise ValueError("invalid bounded lab workload")
    idx = sizes.index(initial_size)
    offset = attempts = retries = streak = consecutive_failures = 0
    received = hashlib.sha256()
    started = time.monotonic()
    reason = "completed"
    while offset < len(body):
        if attempts >= 80 or time.monotonic() - started >= 180:
            reason = "budget_exhausted"
            break
        chunk = body[offset:offset + sizes[idx]]
        attempts += 1
        attempt_start = time.monotonic()
        try:
            echoed = exchange(chunk)
        except RetryableProbeError as exc:
            retries += 1
            consecutive_failures += 1
            streak = 0
            idx = max(0, idx - 1)
            emit(f"RETRY OFFSET={offset} BYTES={len(chunk)} NEXT={sizes[idx]} REASON={exc}")
            if consecutive_failures >= 4:
                reason = "retry_limit"
                break
            pause(min(2, 0.25 * 2 ** (consecutive_failures - 1)))
            continue
        if echoed != chunk:
            reason = "integrity_error"
            break
        received.update(echoed)
        offset += len(chunk)
        elapsed = time.monotonic() - attempt_start
        emit(f"ACK OFFSET={offset} BYTES={len(chunk)} TIME={elapsed:.3f}")
        consecutive_failures = 0
        if elapsed <= 5:
            streak += 1
            if streak >= 3:
                idx = min(len(sizes) - 1, idx + 1)
                streak = 0
        else:
            streak = 0
        pause(0.25)
    elapsed = max(time.monotonic() - started, 0.001)
    verified = offset == len(body) and received.digest() == hashlib.sha256(body).digest()
    return {
        "verified": verified, "bytes": offset, "target_bytes": len(body),
        "attempts": attempts, "retries": retries, "seconds": round(elapsed, 3),
        "verified_payload_mbps": round(offset * 8 / elapsed / 1e6, 4),
        "reason": reason,
    }


def run_adaptive(url):
    import http.client
    import json
    import socket
    u = urlsplit(url)
    if u.scheme != "https" or not u.hostname or u.username or u.password or u.path != PATH or u.query or u.fragment:
        raise ValueError("use a trusted HTTPS domain and exact lab path")
    token = token_read()
    opener = build_opener(NoRedirect())

    def exchange(chunk):
        req = Request(url, data=chunk, method="POST", headers={
            "Authorization": "Bearer " + token,
            "Content-Type": "application/octet-stream",
            "Cache-Control": "no-store",
        })
        try:
            with opener.open(req, timeout=15) as r:
                echoed = r.read(len(chunk) + 1)
                if r.status != 200 or r.headers.get("X-TP-Lab-SHA256") != hashlib.sha256(echoed).hexdigest():
                    raise ValueError("invalid authenticated echo response")
                return echoed
        except HTTPError as exc:
            # Never keep retrying auth, rate-limit, redirect or policy errors.
            if exc.code in (408, 502, 503, 504):
                raise RetryableProbeError("HTTP_" + str(exc.code)) from exc
            raise ValueError("HTTP_" + str(exc.code)) from exc
        except (OSError, http.client.IncompleteRead) as exc:
            # TLS identity errors must not be treated as recoverable link loss.
            import ssl
            from urllib.error import URLError
            if isinstance(exc, ssl.SSLError) or (
                isinstance(exc, URLError) and isinstance(exc.reason, ssl.SSLError)
            ):
                raise ValueError("TLS_verification_failed") from exc
            raise RetryableProbeError(type(exc).__name__) from exc

    try:
        result = adaptive_transfer(os.urandom(LIMIT), exchange, emit=lambda s: print(s, flush=True))
    except ValueError as exc:
        print("LAB_STOP", str(exc), flush=True)
        return 1
    print("NODE_RESULT " + json.dumps({"node": socket.gethostname(), **result}), flush=True)
    return 0 if result["verified"] else 1



def run_directional(url):
    import http.client
    import json
    from urllib.error import URLError
    u = urlsplit(url)
    local = url == f"http://127.0.0.1:{PORT}{PATH}"
    if not local and (u.scheme != "https" or not u.hostname or u.username or u.password or u.path != PATH or u.query or u.fragment):
        raise ValueError("use trusted HTTPS lab URL or exact loopback URL")
    token = token_read()
    opener = build_opener(NoRedirect())
    results = []
    for mode in ("upload", "download"):
        for size in (16384, 65536, 65536):
            payload = os.urandom(size) if mode == "upload" else str(size).encode("ascii")
            expected = 32 if mode == "upload" else size
            start = time.monotonic()
            result = {"mode": mode, "bytes": size, "verified": False}
            try:
                req = Request(url, data=payload, method="POST", headers={
                    "Authorization": "Bearer " + token,
                    "Content-Type": "application/octet-stream",
                    "Cache-Control": "no-store",
                    "X-TP-Lab-Mode": mode,
                })
                with opener.open(req, timeout=15) as r:
                    body = r.read(expected + 1)
                    result["origin_ms"] = r.headers.get("X-TP-Lab-Origin-Ms")
                    result["verified"] = (
                        r.status == 200 and r.headers.get("X-TP-Lab-Mode") == mode
                        and len(body) == expected
                        and r.headers.get("X-TP-Lab-SHA256") == hashlib.sha256(body).hexdigest()
                        and (mode != "upload" or body == hashlib.sha256(payload).digest())
                    )
                    if not result["verified"]:
                        result["error"] = "unexpected_response"
            except HTTPError as exc:
                result["error"] = "HTTP_" + str(exc.code)
                if exc.code not in (408, 502, 503, 504):
                    print("DIRECTIONAL_STOP " + json.dumps(result), flush=True)
                    return 1
            except (OSError, http.client.IncompleteRead) as exc:
                import ssl
                if isinstance(exc, ssl.SSLError) or (isinstance(exc, URLError) and isinstance(exc.reason, ssl.SSLError)):
                    print("DIRECTIONAL_STOP TLS_verification_failed", flush=True)
                    return 1
                result["error"] = type(exc).__name__
            elapsed = max(time.monotonic() - start, 0.000001)
            result["seconds"] = round(elapsed, 3)
            result["payload_mbps"] = round(size * 8 / elapsed / 1e6, 4) if result["verified"] else 0
            print("DIRECTION " + json.dumps(result), flush=True)
            results.append(result)
            if result.get("error") == "unexpected_response":
                return 1
            time.sleep(0.5)
    print(f"DIRECTIONAL_SUCCESS={sum(r['verified'] for r in results)}/{len(results)}", flush=True)
    return 0 if all(r["verified"] for r in results) else 1


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="action", required=True)
    sub.add_parser("keygen")
    sub.add_parser("serve")
    probe = sub.add_parser("probe")
    probe.add_argument("url")
    probe.add_argument("--rounds", type=int, choices=(1, 2, 3), default=2)
    adaptive = sub.add_parser("adaptive")
    adaptive.add_argument("url")
    directional = sub.add_parser("directional")
    directional.add_argument("url")
    a = p.parse_args()
    if a.action == "keygen":
        token_create()
        print("TOKEN_CREATED", flush=True)
    elif a.action == "serve":
        serve()
    elif a.action == "directional":
        return run_directional(a.url)
    elif a.action == "adaptive":
        return run_adaptive(a.url)
    else:
        return run_probe(a.url, a.rounds)
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
