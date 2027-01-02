"""Stands in for the service: answers on a socket after a while, and says how it was asked.

`SLOW` is a file with the seconds that it takes to start, `RUNS` one with a line for each start.
"""

import json
import os
import socketserver
import sys
import time
from http.server import BaseHTTPRequestHandler
from pathlib import Path


class Answers(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def address_string(self):
        return "here"

    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.headers.get("Upgrade"):
            return self.echo()
        if self.path == "/v1/end":
            os._exit(1)
        login = self.headers.get("Tailscale-User-Login")
        if login not in (None, "me@example.com"):
            return self.tell(403, {"problem": "this account may not look"})
        self.tell(200, {"path": self.path, "run": len(RUNS.read_text().splitlines())})

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        self.tell(201, {"sent": body.decode()})

    def tell(self, status, what):
        body = json.dumps(what).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("ETag", f'"{len(body)}"')
        self.send_header("Touchstone-At", "2026-01-01T00:00:00Z")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def echo(self):
        self.send_response(101)
        self.send_header("Upgrade", "echo")
        self.send_header("Connection", "Upgrade")
        self.end_headers()
        self.wfile.flush()
        while line := self.rfile.readline():
            self.wfile.write(line.upper())
        self.close_connection = True


class Service(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


RUNS = Path(os.environ["RUNS"])
with RUNS.open("a") as runs:
    runs.write(f"{os.getpid()}\n")
time.sleep(float(Path(os.environ["SLOW"]).read_text()))
Service(sys.argv[sys.argv.index("--socket") + 1], Answers).serve_forever()
