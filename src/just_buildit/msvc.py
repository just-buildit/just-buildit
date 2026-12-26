"""
msvc.py — the compiler environment a build needs on Windows.

clang-cl compiles against Visual Studio's headers and libraries, and finds
them through variables that a "Developer PowerShell" sets. In a plain window
they are not set, so every build failed there. `environment()` asks Visual
Studio's own `vcvarsall.bat` for them, for the architecture of the Python the
extension is built for: an ARM64 Python cannot load an x64 extension, and the
other way round.

Public: just-makeit calls `environment()` and `missing()` for the builds it
runs itself, so a change to either is a change to an interface. It is written
in terms of a `sysconfig.get_platform()` string and an environment mapping,
not of the running interpreter.
"""

from __future__ import annotations

import os
import subprocess
from pathlib import Path
from typing import Mapping

WINDOWS_PAGE = "https://just-buildit.github.io/just-buildit/examples/#windows"

# sysconfig.get_platform() -> vcvarsall's name for the same target.
_ARCH = {"win-amd64": "x64", "win-arm64": "arm64", "win32": "x86"}

# The ARM64 tools are a component of their own: a Visual Studio can have
# either without the other.
_X86_X64 = "Microsoft.VisualStudio.Component.VC.Tools.x86.x64"
_TOOLS = {
    "arm64": "Microsoft.VisualStudio.Component.VC.Tools.ARM64",
    "x64": _X86_X64,
    "x86": _X86_X64,
}


def arch_of(platform_tag: str) -> str:
    """Return vcvarsall's name for a `sysconfig.get_platform()` string.

    >>> arch_of("win-arm64")
    'arm64'
    """
    try:
        return _ARCH[platform_tag]
    except KeyError:
        raise RuntimeError(
            f"just-buildit cannot build for a {platform_tag} Python on "
            f"Windows; it knows {', '.join(sorted(_ARCH))}."
        ) from None


def _parse_set(text: str) -> dict[str, str]:
    r"""Parse the output of cmd's `set`.

    Names come back in upper case, as `os.environ` holds them on Windows, so
    `Path` replaces `PATH` instead of standing beside it. A line with nothing
    before its first `=` is cmd's per-drive directory, not a variable.

    >>> _parse_set("Path=C:\\a\r\n=C:=C:\\x\r\nLib=x=y\r\n")
    {'PATH': 'C:\\a', 'LIB': 'x=y'}
    """
    pairs = (line.partition("=") for line in text.splitlines())
    return {name.upper(): value for name, sep, value in pairs if name and sep}


def _vcvarsall(arch: str) -> Path | None:
    """Return the newest Visual Studio's vcvarsall.bat with arch's tools."""
    base = os.environ.get("PROGRAMFILES(X86)", r"C:\Program Files (x86)")
    vswhere = Path(base, "Microsoft Visual Studio", "Installer", "vswhere.exe")
    if not vswhere.is_file():
        return None
    cmd = [str(vswhere), "-latest", "-products", "*", "-utf8"]
    cmd += ["-requires", _TOOLS[arch], "-property", "installationPath"]
    r = subprocess.run(cmd, capture_output=True, encoding="utf-8")
    where = r.stdout.strip()
    if r.returncode != 0 or not where:
        return None
    return Path(where, "VC", "Auxiliary", "Build", "vcvarsall.bat")


def environment(
    platform_tag: str, env: Mapping[str, str]
) -> dict[str, str] | None:
    """Return the variables to add to `env` so clang-cl can build.

    Empty when `env` already has a developer environment for the right
    architecture, None when no Visual Studio has the tools. Raises
    RuntimeError when `env` is set up for another architecture, because the
    build would succeed and the import would fail.

    `env` is a complete environment, such as a copy of os.environ: Visual
    Studio's own script runs with it.
    """
    arch = arch_of(platform_tag)
    loaded = env.get("VSCMD_ARG_TGT_ARCH", "").lower()
    if loaded:
        if loaded == arch:
            return {}
        raise RuntimeError(
            f"This window builds for {loaded}, but the Python being built "
            f"for is {arch} and could not load the result.\n\n"
            f"Use a plain window, where {arch} is set up for you, or a "
            f"Python for {loaded}.\nSee {WINDOWS_PAGE}"
        )
    bat = _vcvarsall(arch)
    if bat is None:
        return None
    # One string, not a list: cmd strips the outer quotes and keeps the
    # path's own, which a list's quoting would escape. /u makes `set` print
    # UTF-16, so no value depends on the console's code page.
    r = subprocess.run(
        f'cmd.exe /d /u /c "call "{bat}" {arch} >nul 2>&1 && set"',
        capture_output=True,
        # The caller's variables, not this process's: `set` prints them all,
        # and a build started inside another one would get the outer build's
        # JUST_BUILDIT_OUTPUT_DIR back.
        env=dict(env),
    )
    found = _parse_set(r.stdout.decode("utf-16-le", "replace"))
    # Read back, not trusted: vcvarsall can refuse its argument and exit 0.
    if r.returncode != 0 or found.get("VSCMD_ARG_TGT_ARCH") != arch:
        raise RuntimeError(
            f"{bat} did not set up a build for {arch}.\nSee {WINDOWS_PAGE}"
        )
    return found


def install_command(arch: str) -> str:
    """Return the one line that installs everything a build needs."""
    parts = (
        "Microsoft.VisualStudio.Workload.VCTools",
        "Microsoft.VisualStudio.Component.VC.Llvm.Clang",
        _TOOLS[arch],
    )
    adds = " ".join(f"--add {p}" for p in parts)
    return (
        "winget install Microsoft.VisualStudio.BuildTools --override "
        f'"--passive --wait --includeRecommended {adds}"'
    )


def missing(platform_tag: str) -> str:
    """Return the message for a machine that cannot compile."""
    arch = arch_of(platform_tag)
    return (
        f"No clang-cl, or no Visual Studio C++ tools for {arch}, were "
        "found.\n\n"
        f"Install both with:\n\n  {install_command(arch)}\n\n"
        "If the Build Tools are installed already, add these in the Visual "
        "Studio Installer:\n"
        "  C++ Clang Compiler for Windows\n"
        f"  MSVC C++ build tools for {arch}\n\n"
        f"See {WINDOWS_PAGE}"
    )
