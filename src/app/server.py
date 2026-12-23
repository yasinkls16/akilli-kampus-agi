"""Kampüs portalının iki örneği de aynı HTTP hizmetini çalıştırır."""

import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

INSTANCE = os.environ["INSTANCE_ID"]
ROUTES = {"/": "Akıllı Kampüs", "/ping": "pong", "/health": "ok"}


class Portal(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_HEAD(self):
        path = urlsplit(self.path).path
        body = json.dumps(
            {"instance": INSTANCE, "message": ROUTES.get(path, "Bulunamadı")},
            ensure_ascii=False,
        ).encode()
        self.send_response(200 if path in ROUTES else 404)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Instance", INSTANCE)
        self.end_headers()
        return body

    def do_GET(self):
        self.wfile.write(self.do_HEAD())


if __name__ == "__main__":
    ThreadingHTTPServer(("", int(os.getenv("PORT", "8080"))), Portal).serve_forever()
