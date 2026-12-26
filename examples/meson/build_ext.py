"""Build with Meson, then hand the extension to just-buildit."""

import os
import shutil
import subprocess
from pathlib import Path

build = Path("_build")
# Start clean: an old _build remembers tools from a finished pip install.
shutil.rmtree(build, ignore_errors=True)

subprocess.run(
    [
        "meson",
        "setup",
        str(build),
        "-Dbuildtype=release",
        f"-Dpython_path={os.environ['JUST_BUILDIT_PYTHON']}",
    ],
    check=True,
    env={**os.environ, "CC": os.environ["JUST_BUILDIT_CC"]},
)
subprocess.run(["meson", "compile", "-C", str(build)], check=True)

for ext in build.glob(f"*{os.environ['JUST_BUILDIT_EXT_SUFFIX']}"):
    shutil.copy2(ext, os.environ["JUST_BUILDIT_OUTPUT_DIR"])
