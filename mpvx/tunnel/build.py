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
# Android requires c-shared. Set the SONAME so Android loads the bundled ABI.
mode, flags = "c-archive", "-s -w"
if output.endswith(".so"):
    mode = "c-shared"
    flags += " -extldflags=-Wl,-soname,libmpvxwg.so,-z,max-page-size=16384"
subprocess.run([go, "build", "-buildvcs=false", "-trimpath", "-buildmode=" + mode,
                "-ldflags=" + flags, "-o", str(Path(output).resolve()), "."],
               env=env, cwd=Path(__file__).resolve().parent, check=True)
