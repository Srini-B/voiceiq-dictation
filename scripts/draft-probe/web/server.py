#!/usr/bin/env python3
"""Serves fields.html for the draft probe and collects what the page logs.

    server.py PORT LOGFILE

GET  /fields.html?field=...   the page (and vendor/ for the rich editor)
POST /log                     appends the JSON body as one line to LOGFILE
POST /rewrite?page=ID         asks that page's script to set its own value once
GET  /rewrite?page=ID         the page polls this; "1" once after a request
"""
import http.server
import os
import sys
import urllib.parse

ROOT = os.path.dirname(os.path.abspath(__file__))
PORT = int(sys.argv[1])
LOG = sys.argv[2]
rewrites = set()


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
        if self.path.startswith("/rewrite"):
            page = self._page()
            hit = page in rewrites
            rewrites.discard(page)
            return self._reply(b"1" if hit else b"")
        return super().do_GET()

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path.startswith("/log"):
            with open(LOG, "ab") as handle:
                handle.write(body.replace(b"\n", b" ") + b"\n")
        elif self.path.startswith("/rewrite"):
            rewrites.add(self._page())
        self._reply()


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
