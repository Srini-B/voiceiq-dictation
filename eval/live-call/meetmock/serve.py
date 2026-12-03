#!/usr/bin/env python3
"""Serve the Meet mock over HTTPS so a throwaway Chrome reaches it as
https://meet.google.com/abc-defg-hij (Chrome maps the host here with
--host-resolver-rules and skips the self-signed certificate with
--ignore-certificate-errors; meet.google.com is HSTS-preloaded, so plain HTTP
is upgraded).

Usage: serve.py PORT   (run in this folder; makes cert.pem/key.pem if missing)
"""
import http.server, os, ssl, subprocess, sys, time

port = int(sys.argv[1]) if len(sys.argv) > 1 else 8443
here = os.path.dirname(os.path.abspath(__file__))
os.chdir(here)
# The certificate lasts 2 days; an older one is made again.
if not os.path.exists("cert.pem") or time.time() - os.path.getmtime("cert.pem") > 86400:
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=meet.google.com",
                    "-keyout", "key.pem", "-out", "cert.pem"], check=True, capture_output=True)


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path.split("?")[0] == "/abc-defg-hij":
            self.path = "/index.html"
        return super().do_GET()


server = http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain("cert.pem", "key.pem")
server.socket = context.wrap_socket(server.socket, server_side=True)
print(f"serving https://meet.google.com/abc-defg-hij on 127.0.0.1:{port}", flush=True)
server.serve_forever()
