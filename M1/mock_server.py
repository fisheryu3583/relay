#!/usr/bin/env python3
"""M1 local subscription mock and target server.

Serves the four subscription fixtures over the LAN for the iPhone under test.
HTTP is intentionally allowed here because this is a local test host.
"""
import datetime
import http.server
import os
import threading

ROOT = os.path.dirname(os.path.abspath(__file__))
FIXTURES = os.path.join(ROOT, "fixtures")
M2_FIXTURES = os.path.join(os.path.dirname(ROOT), "M2", "fixtures")
LOG = os.environ.get("M1_LOG", os.path.join(ROOT, "mock-requests.log"))
PORT = int(os.environ.get("M1_PORT", "18081"))
TARGET_TOKEN = "m1-target-ok-20261206"
TRAFFIC = "upload=123456; download=2345678; total=10737418240; expire=1798761600"

FILES = {
    "/base64": ("base64.txt", "text/plain"),
    "/plain": ("plain.txt", "text/plain"),
    "/clash": ("clash.yaml", "text/yaml"),
    "/sip008": ("sip008.json", "application/json"),
    "/singbox": ("singbox.json", "application/json"),
    "/m2-clash": (os.path.join(M2_FIXTURES, "clash-m2.yaml"), "text/yaml"),
    "/m2-plain": (os.path.join(M2_FIXTURES, "plain-no-rules.txt"), "text/plain"),
    "/rules/direct.yaml": (os.path.join(M2_FIXTURES, "rules-direct.yaml"), "text/yaml"),
}


def log(message):
    with open(LOG, "a", encoding="utf-8") as handle:
        handle.write(message + "\n")


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "M1Mock/1.0"

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        ua = self.headers.get("User-Agent", "")
        log(
            f"{datetime.datetime.now().isoformat(timespec='seconds')} "
            f"client={self.client_address[0]} path={path} ua={ua!r}"
        )
        if path == "/target":
            body = f"<html><body><h1>M1 TARGET OK</h1><p>{TARGET_TOKEN}</p></body></html>".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if path.startswith("/m2/"):
            target = path[len("/m2/"):]
            body = f"M2 TARGET {target} {TARGET_TOKEN}\n".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if path == "/favicon.ico":
            self.send_response(204)
            self.end_headers()
            return
        entry = FILES.get(path)
        if entry is not None and os.path.isabs(entry[0]):
            filename, content_type = entry
            with open(filename, "rb") as handle:
                body = handle.read()
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Subscription-Userinfo", TRAFFIC)
            self.send_header("Profile-Update-Interval", "60")
            self.end_headers()
            self.wfile.write(body)
            return
        if entry is None:
            self.send_response(404)
            self.end_headers()
            self.wfile.write(b"not found")
            return
        filename, content_type = entry
        with open(os.path.join(FIXTURES, filename), "rb") as handle:
            body = handle.read()
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Subscription-Userinfo", TRAFFIC)
        self.send_header("Profile-Update-Interval", "60")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        pass


def main():
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    open(LOG, "a").close()
    server = http.server.ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    log(f"mock server started token={TARGET_TOKEN}")
    server.serve_forever()


if __name__ == "__main__":
    main()
