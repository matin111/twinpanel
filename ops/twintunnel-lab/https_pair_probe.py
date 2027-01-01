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
                body = self.rfile.read(int(length))
                if len(body) != int(length):
                    return self.reject(400)
                self.send_response(200)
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

def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="action", required=True)
    sub.add_parser("keygen")
    sub.add_parser("serve")
    probe = sub.add_parser("probe")
    probe.add_argument("url")
    probe.add_argument("--rounds", type=int, choices=(1, 2, 3), default=2)
    a = p.parse_args()
    if a.action == "keygen":
        token_create()
        print("TOKEN_CREATED", flush=True)
    elif a.action == "serve":
        serve()
    else:
        return run_probe(a.url, a.rounds)
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
