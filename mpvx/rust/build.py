import os
from pathlib import Path
import shutil
import subprocess
import sys

cargo, target, output = sys.argv[1:]
dest = Path(output).resolve()
build = dest.parent / "mpvx-cargo"
args = [cargo, "build", "--locked", "--release", "--target-dir", str(build)]
if target:
    args += ["--target", target]
subprocess.run(args, cwd=Path(__file__).resolve().parent, check=True,
               env=dict(os.environ, CARGO_PROFILE_RELEASE_PANIC="abort"))
shutil.copyfile(build / target / "release/libmpvx_native.a", dest)
