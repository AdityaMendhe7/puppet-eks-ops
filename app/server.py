import json
import os
import signal
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

import telemetry

requests_total = 0
lock = threading.Lock()
version = os.environ.get("RELEASE_VERSION", "dev")


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlsplit(self.path).path
        route = path if path in ("/", "/healthz", "/readyz", "/metrics") else "other"
        started = time.monotonic()
        status = 500
        with telemetry.request_span(route) as span:
            try:
                status = self.serve_request(path)
            finally:
                telemetry.record(span, route, status, time.monotonic() - started)

    def serve_request(self, path):
        global requests_total
        with lock:
            requests_total += 1
            count = requests_total
        if path == "/metrics":
            body = f"# TYPE http_requests_total counter\nhttp_requests_total {count}\n".encode()
            status, content_type = 200, "text/plain; version=0.0.4"
        elif path in ("/healthz", "/readyz", "/"):
            body = json.dumps({"status": "ok", "release": version}).encode()
            status, content_type = 200, "application/json"
        else:
            body = b'{"error":"not found"}'
            status, content_type = 404, "application/json"
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        print(json.dumps({"event": "request", "status": status}), flush=True)
        return status

    def log_message(self, format, *args):
        pass


if __name__ == "__main__":
    server = ThreadingHTTPServer(("0.0.0.0", 8080), Handler)
    def stop(signum, frame):
        threading.Thread(target=server.shutdown, daemon=True).start()
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    try:
        server.serve_forever()
    finally:
        server.server_close()
