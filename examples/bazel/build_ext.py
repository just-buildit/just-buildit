"""Build with Bazel, then hand the extension to just-buildit."""

import os
import shutil
import subprocess
from pathlib import Path

env = os.environ

# Bazel starts its actions with an almost empty environment, so whatever the
# compile line in BUILD.bazel reads is passed by name. INCLUDE and LIB are
# where clang-cl finds Visual Studio's files; they are set on Windows only.
passed = [
    "JUST_BUILDIT_CC",
    "JUST_BUILDIT_INCLUDE_DIR",
    "JUST_BUILDIT_LDFLAGS",
    "JUST_BUILDIT_LIBS",
    "PATH",
    "INCLUDE",
    "LIB",
]

subprocess.run(
    [
        "bazel",
        "build",
        "//:greeter_so",
        *(f"--action_env={name}={env[name]}" for name in passed if name in env),
    ],
    check=True,
)

name = env["JUST_BUILDIT_NAME"] + env["JUST_BUILDIT_EXT_SUFFIX"]
shutil.copy2(
    "bazel-bin/greeter.so", Path(env["JUST_BUILDIT_OUTPUT_DIR"], name)
)
