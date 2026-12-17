#!/usr/bin/env python3
"""Exercise the real app against a local test server with an isolated profile."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import subprocess
import sys
import threading
import tempfile
import re
from raster import png


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def do_GET(self):
        self.send_response(200)
        if self.path == "/download":
            contents = b"fixture-payload"
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", 'attachment; filename="download.pdf"')
        else:
            title = {"/": "Local fixture", "/second": "Second page", "/private": "Private"}.get(self.path, "Fixture")
            self.send_header("Content-Type", "text/html;charset=UTF-8")
            contents = f"""<!doctype html>
                <html><title>{title}</title><style>
                body {{font: 20px system-ui; margin: 15vh auto; max-width: 700px}}
                a {{display:block; padding: 14px 0; color: #b92742}}
                </style><main><h1>{title}</h1>
                <p>brwsr · WebKit integration check</p>
                <a id="next" href="/second">Next</a>
                <a id="file" href="/download">Annual Report</a></main></html>""".encode()
        self.send_header("Content-Length", str(len(contents)))
        self.end_headers()
        self.wfile.write(contents)


root = Path(__file__).resolve().parents[1]
app = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "dist/brwsr.app"
with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        process = subprocess.run([str(app / "Contents/MacOS/brwsr"), "--self-check",
                                  str(server.server_port)], capture_output=True, timeout=100, text=True)
    finally:
        server.shutdown()
for line in process.stdout.splitlines():
    if line.startswith("CAPTURE ") and os.environ.get("BRWSR_CAPTURE") == "1":
        _, name, width, height, raw = line.split(" ", 4)
        target = Path(raw)
        if (not re.fullmatch(r"[a-z]+", name)
                or not re.fullmatch(r"brwsr-[0-9A-Fa-f-]{36}\.rgba", target.name)
                or target.parent.resolve() != Path(tempfile.gettempdir()).resolve()
                or target.is_symlink() or not target.is_file()):
            raise ValueError("Invalid self-check output path")
        folder = root / ".local"
        folder.mkdir(exist_ok=True)
        (folder / f"{name}.png").write_bytes(png(Path(raw).read_bytes(), int(width), int(height)))
        Path(raw).unlink()
    else:
        print(line)
if process.returncode or "BRWSR SELF-CHECK OK" not in process.stdout:
    print(process.stderr[-3500:], file=sys.stderr)
    sys.exit(1)
