"""Put a pinned bazelisk in a folder, as `bazel`.

CI's Bazel jobs used to install Bazel with apt, which pulled a whole JDK from
the Ubuntu mirrors on each of seven legs and failed whenever any repository
of the runner image was broken (#38). bazelisk is one file from GitHub, and
fetches the Bazel that USE_BAZEL_VERSION names.

    python scripts/get-bazelisk.py FOLDER
"""

import hashlib
import http.client
import platform
import sys
import time
import urllib.request
from pathlib import Path

VERSION = "v1.31.0"

# From the release's own `.sha256` files. Change them with VERSION.
SHA256 = {
    "linux-amd64": "37c6c243a5a0d2cb6a16a74012c108c47ae9eb5c0455251881e66e7f393a4ce1",
    "linux-arm64": "202bd85dfd6b427187ffa0cf4892dbae7796ddd37a66f69c75519260492c4aaf",
    "darwin-amd64": "27d346ae674aed387a9b6b8f3b6ebd2aca43af9cf0f751b9544def0c95aeda67",
    "darwin-arm64": "c3e737c6728970d967a9b0a06d1314fe1b829224f13ffc2360b9b97dae8db0d8",
    "windows-amd64": "19ec714cfaae7bffbf9379c4f19cf7f7b22fce7f2573950f6815cb0da977e398",
    "windows-arm64": "4fb1de3f6e66c88a33d7eb119350d32c229f058f6e50580891670781359d0e93",
}

ARCH = {"x86_64": "amd64", "amd64": "amd64", "arm64": "arm64", "aarch64": "arm64"}


def fetch(url, tries=4):
    """Return the bytes at url, trying again when the network fails."""
    for left in range(tries - 1, -1, -1):
        try:
            with urllib.request.urlopen(url, timeout=60) as r:
                return r.read()
        except (OSError, http.client.HTTPException) as e:
            if not left:
                raise
            print(f"{e}; {left} more tries", file=sys.stderr)
            time.sleep(5)


def main(folder):
    """Download, check and install bazelisk; print where it is."""
    system = platform.system().lower()
    exe = ".exe" if system == "windows" else ""
    target = f"{system}-{ARCH[platform.machine().lower()]}"
    data = fetch(
        "https://github.com/bazelbuild/bazelisk/releases/download/"
        f"{VERSION}/bazelisk-{target}{exe}"
    )
    found = hashlib.sha256(data).hexdigest()
    if found != SHA256[target]:
        sys.exit(f"bazelisk {VERSION} {target}: sha256 is {found}")
    out = Path(folder, f"bazel{exe}")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(data)
    out.chmod(0o755)
    print(out)


if __name__ == "__main__":
    main(sys.argv[1])
