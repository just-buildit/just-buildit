"""Compile every .c file under src/ into its own extension module.

The same command works on Linux, macOS and Windows: just-buildit says which
compiler, flags and file name to use.
"""

import os
import shlex
import shutil
import subprocess
from pathlib import Path

src = Path("src")
out = Path(os.environ["JUST_BUILDIT_OUTPUT_DIR"])

# The Python files ship as they are, in the same folders.
shutil.copytree(
    src,
    out,
    ignore=shutil.ignore_patterns("*.c", "__pycache__"),
    dirs_exist_ok=True,
)

for source in src.rglob("*.c"):
    target = (out / source.relative_to(src)).with_suffix(
        os.environ["JUST_BUILDIT_EXT_SUFFIX"]
    )
    subprocess.run(
        [
            *shlex.split(os.environ["JUST_BUILDIT_CC"]),
            *shlex.split(os.environ["JUST_BUILDIT_LDFLAGS"]),
            f"-I{os.environ['JUST_BUILDIT_INCLUDE_DIR']}",
            str(source),
            "-o",
            str(target),
            *shlex.split(os.environ["JUST_BUILDIT_LIBS"]),
        ],
        check=True,
    )
