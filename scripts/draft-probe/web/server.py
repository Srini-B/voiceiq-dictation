#!/usr/bin/env python3
"""Serves fields.html for the draft probe and collects what the page logs.

    server.py PORT LOGFILE

GET  /fields.html?field=...   the page (and vendor/ for the rich editor)
POST /log                     appends the JSON body as one line to LOGFILE
POST /act?page=ID             queues the JSON body, an edit for that page's
                              script to make: {"do": "rewrite" | "reset" |
                              "caretStart" | "clear" | "append", ...}
GET  /act?page=ID             the page polls this; the oldest queued edit, or ""
"""
import http.server
import os
import sys
import urllib.parse

ROOT = os.path.dirname(os.path.abspath(__file__))
PORT = int(sys.argv[1])
LOG = sys.argv[2]
actions = {}


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    def log_message(self, *args):
        pass

    def _page(self):
        return urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query).get("page", [""])[0]

    def _reply(self, body=b""):
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.startswith("/act"):
            queue = actions.get(self._page()) or []
            return self._reply(queue.pop(0) if queue else b"")
        return super().do_GET()

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path.startswith("/log"):
            with open(LOG, "ab") as handle:
                handle.write(body.replace(b"\n", b" ") + b"\n")
        elif self.path.startswith("/act"):
            actions.setdefault(self._page(), []).append(body)
        self._reply()


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
