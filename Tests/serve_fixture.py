"""Serve only the two synthetic test files over loopback, including HLS byte ranges."""
import re
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

media = Path(__file__).resolve().parent / 'Media'


class WeakLink:
    """One shared pause, even if AVPlayer coalesces segments or requests them concurrently."""

    def __init__(self):
        playlist = (media / 'fixture.m3u8').read_text(encoding='utf-8')
        ranges = re.findall(r'#EXTINF:([\d.]+),\s+#EXT-X-BYTERANGE:(\d+)@(\d+)', playlist)
        self.segments = [(float(seconds), int(offset) + int(size)) for seconds, size, offset in ranges]
        self.boundary = self.segments[1][1]  # After the first two 2-second segments.
        self.sent = bytearray(self.segments[-1][1])
        self.lock = threading.Lock()
        self.resume_at = None

    def write(self, output, data, start, stop):
        if start < self.boundary < stop:
            # A full-file request should still receive the first four seconds immediately.
            self.write(output, data, start, self.boundary)
            start = self.boundary
        if start >= self.boundary:
            with self.lock:
                if self.resume_at is None:
                    self.resume_at = time.monotonic() + 1.5
                    print(f'Weak HLS: pausing at byte {self.boundary} for 1.5s', flush=True)
            time.sleep(max(0, self.resume_at - time.monotonic()))
        output.write(data[start:stop])
        output.flush()
        with self.lock:
            self.sent[start:stop] = b'\x01' * (stop - start)
            prefix = self.sent.find(0)
            if prefix < 0:
                prefix = len(self.sent)
            seconds = sum(duration for duration, end in self.segments if end <= prefix)
            print(f'Weak HLS: bytes {start}-{stop - 1}, contiguous media sent {seconds:.1f}s', flush=True)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        weak = self.path.startswith('/weak/')
        path = self.path[len('/weak'):] if weak else self.path
        if path not in ('/fixture.m3u8', '/fixture.mp4'):
            return self.send_error(404)
        data = (media / path[1:]).read_bytes()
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
        if weak:
            self.send_header('Cache-Control', 'no-store')
        if span:
            self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
        self.end_headers()
        if self.command == 'GET':
            if weak and path == '/fixture.mp4':
                try:
                    self.server.weak_link.write(self.wfile, data, start, end + 1)
                except (BrokenPipeError, ConnectionResetError):
                    pass  # The player may cancel a pending range during shutdown.
                return
            self.wfile.write(data[start:end + 1])

    do_HEAD = do_GET


if __name__ == '__main__':
    with ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server:
        server.weak_link = WeakLink()
        threading.Thread(target=server.serve_forever, daemon=True).start()
        stream = f'http://127.0.0.1:{server.server_port}/fixture.m3u8'
        subprocess.run([sys.argv[1], str(media / 'local.mp4'), stream], check=True, timeout=120)
        server.shutdown()
