"""Exercise the preview ABI against local, cached HTTP and uncached VOD."""
import http.server
import os
from pathlib import Path
import re
import subprocess
import tempfile
import threading

root = Path.cwd()
build = root / "build"
fixture_env = dict(os.environ)
fixture_env.pop("LD_LIBRARY_PATH", None)
with tempfile.TemporaryDirectory() as directory:
    media = Path(directory)
    commands = [
        ["-f", "lavfi", "-i", "testsrc2=s=640x360:r=24", "-t", "4",
         "-c:v", "libx264", "-g", "24", "-movflags", "+faststart", "clip.mp4"],
        ["-i", "clip.mp4", "-c", "copy", "-hls_time", "1", "clip.m3u8"],
        ["-i", "clip.mp4", "-c", "copy", "-seg_duration", "1", "clip.mpd"],
    ]
    for args in commands:
        subprocess.run(["ffmpeg", "-loglevel", "error", *args], cwd=media,
                       env=fixture_env, check=True)
    preview = media / "preview"
    subprocess.run(["cc", "-I" + str(root / "include"), root / "mpvx/test-preview.c",
                    "-L" + str(build), "-Wl,-rpath," + str(build), "-lmpv",
                    "-o", preview], check=True)

    class Origin(http.server.BaseHTTPRequestHandler):
        requests = 0

        def log_message(self, *_args):
            pass

        def do_GET(self):
            name = self.path.split("?", 1)[0].rsplit("/", 1)[-1]
            path = media / name
            if not path.is_file():
                self.send_error(404)
                return
            type(self).requests += 1
            data = path.read_bytes()
            requested = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            start = int(requested[1]) if requested else 0
            end = min(int(requested[2]), len(data) - 1) if requested and requested[2] else len(data) - 1
            if start > end:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{len(data)}")
                self.end_headers()
                return
            self.send_response(206 if requested else 200)
            if requested:
                self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
            self.send_header("Content-Length", str(end - start + 1))
            self.send_header("Accept-Ranges", "bytes")
            self.end_headers()
            try:
                self.wfile.write(data[start:end + 1])
            except (BrokenPipeError, ConnectionResetError):
                pass

    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Origin) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            base = f"http://127.0.0.1:{server.server_port}"
            subprocess.run([preview, media / "clip.mp4", "local"], check=True, timeout=25)
            before = Origin.requests
            subprocess.run([preview, base + "/clip.mp4"], check=True, timeout=25)
            assert Origin.requests == before + 1, "cached preview reopened the media"
            for name in ("clip.mp4", "clip.m3u8", "clip.mpd"):
                subprocess.run([preview, base + "/" + name, "uncached"],
                               check=True, timeout=25)
        finally:
            server.shutdown()
