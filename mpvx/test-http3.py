"""Run a local HTTP/3-only VOD origin. No public network or system CA changes."""
import asyncio
import os
from pathlib import Path
import subprocess
import tempfile

from aioquic.asyncio import QuicConnectionProtocol, serve
from aioquic.h3.connection import H3_ALPN, H3Connection
from aioquic.h3.events import HeadersReceived
from aioquic.quic.configuration import QuicConfiguration


class Origin(QuicConnectionProtocol):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.http = H3Connection(self._quic)

    def quic_event_received(self, event):
        for msg in self.http.handle_event(event):
            if not isinstance(msg, HeadersReceived):
                continue
            headers = dict(msg.headers)
            offset = int(headers.get(b"range", b"bytes=0-")[6:].split(b"-")[0])
            response = [(b":status", b"206" if b"range" in headers else b"200"),
                        (b"content-type", b"video/mp4"),
                        (b"content-length", str(len(data) - offset).encode()),
                        (b"accept-ranges", b"bytes")]
            if b"range" in headers:
                response.append((b"content-range",
                                 f"bytes {offset}-{len(data)-1}/{len(data)}".encode()))
            self.http.send_headers(msg.stream_id, response)
            self.http.send_data(msg.stream_id, data[offset:], end_stream=True)


async def main():
    with tempfile.TemporaryDirectory() as tmp:
        key, cert = Path(tmp)/"key.pem", Path(tmp)/"cert.pem"
        subprocess.run(["openssl", "req", "-x509", "-newkey", "ec",
                        "-pkeyopt", "ec_paramgen_curve:P-256", "-nodes",
                        "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1",
                        "-days", "1", "-keyout", key, "-out", cert], check=True)
        cfg = QuicConfiguration(is_client=False, alpn_protocols=H3_ALPN)
        cfg.load_cert_chain(cert, key)
        server = await serve("127.0.0.1", 0, configuration=cfg, create_protocol=Origin)
        port = server._transport.get_extra_info("sockname")[1]
        try:
            proc = await asyncio.create_subprocess_exec(
                "build/mpv", "--no-config", "--load-scripts=no", "--curl-enabled=yes",
                "--curl-http-version=3only", "--tls-verify=yes", f"--tls-ca-file={cert}",
                "--ao=null", "--vo=null", "--frames=5",
                "--term-playing-msg=net=${mpvx-net-stats}", f"https://127.0.0.1:{port}/clip.mp4",
                stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT,
                env=dict(os.environ, NO_PROXY="127.0.0.1", no_proxy="127.0.0.1"))
            try:
                out, _ = await asyncio.wait_for(proc.communicate(), timeout=12)
            finally:
                if proc.returncode is None:
                    proc.kill()
                    await proc.wait()
            assert proc.returncode == 0 and b'"http-version":30' in out, out
            print("HTTP/3 playback verified")
        finally:
            server.close()


data = Path("build/wg.mp4").read_bytes()
asyncio.run(main())
