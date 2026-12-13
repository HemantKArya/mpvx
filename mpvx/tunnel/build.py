import os
from pathlib import Path
import subprocess
import sys

go, target, output = sys.argv[1:]
env = dict(os.environ, CGO_ENABLED="1")
if target:
    arch = target.split("-")[0]
    env["GOARCH"] = {"aarch64": "arm64", "armv7": "arm", "i686": "386",
                     "x86_64": "amd64"}[arch]
    env["GOOS"] = next(system for system in ("ios", "android", "windows", "linux")
                         if system in target)
    if env["GOOS"] == "windows" and "FFBUILD_CROSS_PREFIX" in env:
        env["CC"] = env["FFBUILD_CROSS_PREFIX"] + "gcc"
# Android supports c-shared code generation but not Go's c-archive mode.
# Archive the PIC objects at external link time. The NDK links them once,
# alongside mpv, so the same export map and page alignment apply to both.
import tempfile

with tempfile.TemporaryDirectory() as tmp:
    mode, flags = "c-archive", "-s -w"
    if env.get("GOOS") == "android":
        linker = Path(tmp) / "archive"
        linker.write_text("""#!/usr/bin/env python3
import os, subprocess, sys
args = sys.argv[1:]
objects = [arg for arg in args if arg.endswith('.o')]
if not any(os.path.basename(obj) == 'go.o' for obj in objects):
    sys.exit('missing Go runtime object')
subprocess.run([os.environ.get('AR', 'llvm-ar'), 'rcs',
                args[args.index('-o') + 1], *objects], check=True)
""")
        linker.chmod(0o700)
        mode = "c-shared"
        flags += f" -linkmode=external -extld={linker}"
    subprocess.run([go, "build", "-buildvcs=false", "-trimpath", "-buildmode=" + mode,
                    "-ldflags=" + flags, "-o", str(Path(output).resolve()), "."],
                   env=env, cwd=Path(__file__).resolve().parent, check=True)
