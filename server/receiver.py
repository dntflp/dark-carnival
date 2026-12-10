#!/usr/bin/env python3
"""Receives Dark Carnival run logs over the home network and stores them on disk.

    POST /runs     one match log: JSONL, every line a JSON object with a string "t" (event type).
                   Optional header X-Install-Id: [0-9a-f]{8,32} (random per install, not a Steam id).
                   201 {"ok": true, "file": ...} | 400 bad log | 403 not allowed | 411/413 size
                   | 429 too many | 507 storage full
    GET  /health   200 "ok"
    anything else  404

Write-only on purpose: nothing can be listed, read or deleted through it. File names are made here,
never taken from the request. Standard library only; settings come from the environment (see
dcruns.service).
"""
import ipaddress
import json
import os
import re
import secrets
import sys
import threading
import time
from collections import defaultdict, deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DIR = os.environ.get("DCRUNS_DIR", "/var/lib/dcruns")
PORT = int(os.environ.get("DCRUNS_PORT", "8797"))
ALLOW = [ipaddress.ip_network(n.strip()) for n in
         os.environ.get("DCRUNS_ALLOW", "192.168.1.0/24,192.168.2.0/24,127.0.0.1/32").split(",") if n.strip()]
MAX_BODY = int(os.environ.get("DCRUNS_MAX_BODY", str(1024 * 1024)))
MAX_LINES = 50000
RATE = int(os.environ.get("DCRUNS_RATE_PER_HOUR", "30"))
QUOTA = int(os.environ.get("DCRUNS_QUOTA_BYTES", str(2 * 1024 ** 3)))
TIMEOUT = 15
INSTALL_ID = re.compile(r"^[0-9a-f]{8,32}$")

lock = threading.Lock()
hits = defaultdict(deque)  # ip -> request times in the last hour
used = 0                   # bytes stored, counted at start and kept up to date


def stored_bytes():
    total = 0
    for root, _, files in os.walk(DIR):
        for f in files:
            try:
                total += os.path.getsize(os.path.join(root, f))
            except OSError:
                pass
    return total


def allowed(ip):
    try:
        addr = ipaddress.ip_address(ip)
    except ValueError:
        return False
    if addr.version == 6 and addr.ipv4_mapped:
        addr = addr.ipv4_mapped
    return any(addr in net for net in ALLOW)


def rate_ok(ip):
    now = time.time()
    with lock:
        q = hits[ip]
        while q and now - q[0] > 3600:
            q.popleft()
        if len(q) >= RATE:
            return False
        q.append(now)
        return True


def valid_log(body):
    """the body as text when it is a run log, else None"""
    # a bad byte (a cut multi-byte character) costs that character, not the whole log
    text = body.decode("utf-8", errors="replace")
    lines = [l for l in text.splitlines() if l.strip()]
    if not lines or len(lines) > MAX_LINES:
        return None
    for line in lines:
        try:
            ev = json.loads(line)
        except ValueError:
            return None
        if not isinstance(ev, dict) or not isinstance(ev.get("t"), str):
            return None
    return "\n".join(lines) + "\n"


def store(text, install_id):
    global used
    data = text.encode("utf-8")
    with lock:
        if used + len(data) > QUOTA:
            return None
        used += len(data)
    day = time.strftime("%Y-%m-%d", time.gmtime())
    folder = os.path.join(DIR, day)
    os.makedirs(folder, exist_ok=True)
    name = "%s_%s_%s.jsonl" % (install_id or "anon", time.strftime("%H%M%S", time.gmtime()), secrets.token_hex(4))
    tmp = os.path.join(folder, "." + name + ".tmp")
    with open(tmp, "wb") as f:
        f.write(data)
    os.chmod(tmp, 0o640)
    os.replace(tmp, os.path.join(folder, name))
    return day + "/" + name


class Handler(BaseHTTPRequestHandler):
    server_version = "dcruns"
    sys_version = ""

    def setup(self):
        super().setup()
        self.request.settimeout(TIMEOUT)  # a client that stalls mid-request doesn't hold a thread

    def reply(self, code, body):
        data = (body if isinstance(body, str) else json.dumps(body)).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json" if not isinstance(body, str) else "text/plain")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if not allowed(self.client_address[0]):
            return self.reply(403, {"ok": False, "error": "not allowed"})
        if self.path == "/health":
            return self.reply(200, "ok")
        self.reply(404, {"ok": False, "error": "not found"})

    def do_POST(self):
        ip = self.client_address[0]
        if not allowed(ip):
            return self.reply(403, {"ok": False, "error": "not allowed"})
        if self.path != "/runs":
            return self.reply(404, {"ok": False, "error": "not found"})
        if not rate_ok(ip):
            return self.reply(429, {"ok": False, "error": "too many requests"})
        length = self.headers.get("Content-Length")
        if length is None or not length.isdigit():
            return self.reply(411, {"ok": False, "error": "length required"})
        if int(length) > MAX_BODY:
            return self.reply(413, {"ok": False, "error": "too large"})
        text = valid_log(self.rfile.read(int(length)))
        if text is None:
            return self.reply(400, {"ok": False, "error": "not a run log"})
        install = (self.headers.get("X-Install-Id") or "").lower()
        name = store(text, install if INSTALL_ID.match(install) else None)
        if name is None:
            return self.reply(507, {"ok": False, "error": "storage full"})
        self.reply(201, {"ok": True, "file": name})

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (self.client_address[0], fmt % args))


def main():
    global used
    os.makedirs(DIR, exist_ok=True)
    used = stored_bytes()
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    server.daemon_threads = True
    sys.stderr.write("dcruns: port %d, dir %s, %d bytes stored, allow %s\n"
                     % (PORT, DIR, used, ", ".join(str(n) for n in ALLOW)))
    server.serve_forever()


if __name__ == "__main__":
    main()
