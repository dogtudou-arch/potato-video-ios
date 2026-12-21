"""Serve only the two synthetic test files over loopback, including HLS byte ranges."""
import re
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

media = Path(__file__).resolve().parent / 'Media'


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in ('/fixture.m3u8', '/fixture.mp4'):
            return self.send_error(404)
        data = (media / self.path[1:]).read_bytes()
        size = len(data)
        span = re.fullmatch(r'bytes=([0-9]+)-([0-9]*)', self.headers.get('Range', ''))
        start, end = 0, size - 1
        if span:
            start = int(span[1])
            end = min(end, int(span[2] or end))
            if start > end:
                return self.send_error(416)
        self.send_response(206 if span else 200)
        self.send_header('Content-Type', 'video/mp4' if self.path.endswith('mp4') else 'application/vnd.apple.mpegurl')
        self.send_header('Accept-Ranges', 'bytes')
        self.send_header('Content-Length', str(end - start + 1))
        if span:
            self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
        self.end_headers()
        if self.command == 'GET':
            self.wfile.write(data[start:end + 1])

    do_HEAD = do_GET


if __name__ == '__main__':
    with ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stream = f'http://127.0.0.1:{server.server_port}/fixture.m3u8'
        subprocess.run([sys.argv[1], str(media / 'fixture.mp4'), stream], check=True, timeout=120)
        server.shutdown()
