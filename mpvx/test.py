"""Local playback checks. Run from the repository root after building."""
import collections
import http.server
import json
import os
from pathlib import Path
import socket
import subprocess as sp
import tempfile
import threading
import time
import urllib.parse

build = Path("build").resolve()
root = Path.cwd()
counts = collections.Counter()
offsets = []


class Origin(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        key = Path(url.path).name
        counts[key] += 1
        if key in ("linear-finite", "live-loop"):
            data = Path("recording.ts").read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "video/mp2t")
            if key == "linear-finite":
                self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if key == "live":
            self.send_response(200)
            self.send_header("Content-Type", "video/mp2t")
            self.end_headers()
            if counts[key] > 4:
                time.sleep(5)
                return
            part = counts[key] - 1
            self.wfile.write(Path(f"v{part}.ts").read_bytes())
            return
        if key == "limit":
            self.send_response(429)
            self.send_header("Retry-After", "10")
            self.end_headers()
            return
        if key == "stall" and counts[key] == 1:
            time.sleep(3)
            return
        if key == "denied" or (key == "busy" and counts[key] == 1):
            self.send_error(403 if key == "denied" else 503)
            return
        if key == "drop" and counts[key] == 1:
            return
        if url.hostname == "proxy.invalid":
            counts["proxied"] += 1
        if key == "v1.ts" and counts[key] == 1:
            self.send_error(502)
            return
        file = Path(key) if key and Path(key).is_file() else Path("clip.mp4")
        data = file.read_bytes()
        start = int(self.headers.get("Range", "bytes=0-")[6:].split("-")[0])
        if key == "partial":
            offsets.append(start)
        self.send_response(206 if "Range" in self.headers else 200)
        self.send_header("Content-Length", str(len(data) - start))
        self.send_header("Accept-Ranges", "bytes")
        if "Range" in self.headers:
            self.send_header("Content-Range", f"bytes {start}-{len(data)-1}/{len(data)}")
        self.end_headers()
        try:
            self.wfile.write(data[start:32768 if key == "partial" and counts[key] == 1 else None])
        except (BrokenPipeError, ConnectionResetError):
            pass


def run_ffmpeg(*args, **kwargs):
    env = os.environ.copy()
    env.pop("LD_LIBRARY_PATH", None)
    sp.run(*args, env=env, **kwargs)


def play(name, *args, fail=False):
    url = base + "/" + name if "://" not in name else name
    result = sp.run([build / "mpv", "--no-config", "--load-scripts=no", "--vo=null", "--ao=null",
                     "--speed=4", "--curl-enabled=yes",
                     "--curl-max-retries=2", "--msg-level=all=warn", *args, url],
                    timeout=15, stdout=sp.PIPE, stderr=sp.STDOUT, text=True)
    print(name, result.returncode, result.stdout[-500:], flush=True)
    assert result.returncode in ([2, 3] if fail else [0]), result.stdout
    return result.stdout


with tempfile.TemporaryDirectory() as folder:
    os.chdir(folder)
    run_ffmpeg(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i",
            "testsrc2=size=640x360:rate=24", "-t", "4", "-g", "24",
            "-c:v", "libx264", "-movflags", "+faststart", "clip.mp4"], check=True)
    for opts in [["-hls_time", "1", "v.m3u8"], ["-seg_duration", "1", "v.mpd"]]:
        run_ffmpeg(["ffmpeg", "-loglevel", "error", "-i", "clip.mp4", "-c", "copy",
                *opts], check=True)
    run_ffmpeg(["ffmpeg", "-loglevel", "error", "-i", "clip.mp4", "-c", "copy",
                "recording.ts"], check=True)
    assert Path("recording.ts").stat().st_size > 65536
    sp.run(["cc", "-I" + str(root / "include"), root / "mpvx/test-preview.c",
            "-L" + str(build), "-Wl,-rpath," + str(build), "-lmpv", "-o", "preview"], check=True)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Origin)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_port}"
    Path("channels.m3u").write_text(
        '#EXTM3U\n#EXTINF:-1 tvg-name="News, HD" group-title="A, B",News, HD\n'
        + base + "/clip.mp4\n", encoding="utf-8")
    title = sp.check_output([build / "mpv", "--no-config", "--load-scripts=no",
                             "--vo=null", "--ao=null", "--frames=3", "--terminal=yes",
                             "--term-playing-msg=title=${playlist/0/title}", "channels.m3u"],
                            timeout=15, text=True)
    assert "title=News, HD" in title, title
    for name in ["drop", "busy", "partial"]:
        assert "Retry 1" in play(name)
    assert 32768 in offsets, offsets
    assert "spool unavailable" not in play("clip.mp4", "--config=yes", "--config-dir=.", "--curl-spool-size=128KiB",
                                          "--curl-buffer-size=64KiB", "--loop-file=2")
    assert "Retry " not in play("denied", fail=True)
    play("http://proxy.invalid/movie", "--http-proxy=" + base)
    assert counts["proxied"]
    play("clip.mp4", "--curl-interface=if!lo")
    assert "Retry 1" in play("stall", "--curl-stall-timeout=1")
    assert "Retry 1" in play("live", "--curl-live-reconnect=yes", "--length=2")
    assert counts["live"] >= 2
    assert "Retry " not in play("linear-finite", "--curl-live-reconnect=yes")
    assert counts["linear-finite"] == 1
    loop = play("live-loop", "--curl-live-reconnect=yes")
    assert "Retry 2" in loop and counts["live-loop"] == 3, loop
    assert "Retry 1" in play("v.m3u8")
    assert counts["v1.ts"] >= 2
    play("v.mpd")
    for name in ["recording.ts", "v.m3u8", "v.mpd"]:
        result = play(name, "--profile=stream-fast", "--frames=3", "--msg-level=all=info",
                      "--term-playing-msg=timeline=${=duration}/${seekable}")
        timeline = next((line.removeprefix("timeline=")
                         for line in result.splitlines()
                         if line.startswith("timeline=")), None)
        assert timeline is not None, result
        duration, seekable = timeline.split("/")
        assert 3.8 <= float(duration) <= 4.2 and seekable == "yes", result
    proc = sp.Popen([build / "mpv", "--no-config", "--vo=null", "--ao=null",
                         "--curl-enabled=yes", base + "/limit"],
                        stdout=sp.DEVNULL, stderr=sp.DEVNULL)
    try:
        for _ in range(40):
            if counts["limit"]:
                break
            time.sleep(0.05)
        time.sleep(0.25)
        assert counts["limit"] == 1 and proc.poll() is None
        proc.terminate()
        assert proc.wait(timeout=2) >= 0
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
    Path("filter.srt").write_text(
        "1\n00:00:00,000 --> 00:00:00,500\nalpha\nomega\n\n"
        "2\n00:00:00,500 --> 00:00:01,000\nalpha beta omega\n", encoding="utf-8")
    subtitles = sp.check_output(
        ["xvfb-run", "-a", build / "mpv", "--no-config", "--vo=x11",
         "--no-audio", "--frames=30", "--cache-adaptive-rebuffer=yes",
         "--sub-file=filter.srt", "--sub-filter-regex-plain=yes",
         "--sub-filter-regex-warn=yes", "--sub-filter-regex-append=alpha[^x]+omega",
         base + "/clip.mp4"], text=True, stderr=sp.STDOUT, timeout=15)
    assert "drop: 'alpha beta omega'" in subtitles, subtitles
    assert subtitles.count("=> drop:") == 1, subtitles
    for clip in ["clip.mp4", base + "/clip.mp4"]:
        before = counts["clip.mp4"]
        sp.run(["./preview", clip], check=True, timeout=25)
        if clip.startswith("http:"):
            assert counts["clip.mp4"] == before + 1, "scrubbing reopened the stream"
    sp.run(["./preview", str(Path("clip.mp4").resolve()), "local"], check=True, timeout=25)
    before = counts["clip.mp4"]
    sp.run(["./preview", base + "/clip.mp4", "uncached"], check=True, timeout=25)
    assert counts["clip.mp4"] > before + 1
    for manifest in ["v.m3u8", "v.mpd"]:
        sp.run(["./preview", base + "/" + manifest, "uncached"], check=True, timeout=25)
    server.shutdown()
    ipc = Path("test-ipc.sock").resolve()
    with sp.Popen([build / "mpv", "--no-config", "--idle=yes",
                   "--input-ipc-server=" + str(ipc)],
                  stdout=sp.DEVNULL, stderr=sp.DEVNULL) as player:
        try:
            with socket.socket(socket.AF_UNIX) as client:
                client.settimeout(3)
                for _ in range(50):
                    try:
                        client.connect(str(ipc))
                        break
                    except (FileNotFoundError, ConnectionRefusedError):
                        time.sleep(0.05)
                else:
                    raise AssertionError("IPC socket did not start")
                with client.makefile("rb") as replies:
                    client.sendall(b'{command=["get_property","idle-active",],request_id=7,}\n')
                    reply = json.loads(replies.readline())
                    assert reply == {"data": True, "request_id": 7, "error": "success"}, reply
        finally:
            player.terminate()
    print("Playback and preview checks passed")
