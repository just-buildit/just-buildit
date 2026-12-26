"""_cli.py — just-buildit command-line interface."""

from __future__ import annotations

import shlex
import sys
from pathlib import Path

_USAGE = """\
Usage: just-buildit <command> [options]

Commands:
  inspect        Dry-run: show build configuration and what would happen
  build [DIR]    Build wheel into DIR (default: dist/)
  sdist [DIR]    Build source distribution into DIR (default: dist/)
  help           Show this message

Options:
  -V, --version  Print just-buildit's own version and exit

Queries (about the project in the current directory):
  --current-version  Print the version it builds as right now
  --next-version     Print the version its next release would carry, for a
                     project that derives its version from git tags
"""


def main() -> None:
    args = sys.argv[1:]
    if not args or args[0] in ("-h", "--help", "help"):
        print(_USAGE, end="")
    elif args[0] in ("-V", "--version"):
        from just_buildit import __version__

        print(__version__)
    elif args[0] == "--current-version":
        _current_version()
    elif args[0] == "--next-version":
        _next_version()
    elif args[0] == "inspect":
        _inspect()
    elif args[0] == "build":
        _build(args[1:])
    elif args[0] == "sdist":
        _sdist_cmd(args[1:])
    else:
        print(f"just-buildit: unknown command '{args[0]}'", file=sys.stderr)
        print("Run 'just-buildit help' for usage.", file=sys.stderr)
        sys.exit(1)


def _current_version() -> None:
    """Print the version this project builds as, and nothing else.

    The number the wheel will carry, whether it is a literal in
    `[project] version` or derived from a git tag. That is the question CI
    asks when it needs to know what it just built -- and with a derived
    version there is no file to read it out of, which is the whole point of
    gh-28.

    Deliberately routed through `_meta.load`, the same call `inspect` and the
    build itself use, rather than a narrower path that reads fewer keys. The
    value has to be *the* version, so it must come from the one resolution
    every artifact goes through; a second, cheaper route would be free to
    disagree with the wheel. That is the opposite trade-off from
    `_version.next_version`, which asks only which SOURCE is declared and so
    reads the two keys it needs -- a different question, not a different
    answer to the same one.

    Bare on stdout for `VERSION=$(just-buildit --current-version)`, with every
    diagnostic on stderr and a non-zero exit.
    """
    from . import _meta
    from ._version import VersionError

    project_root = Path.cwd()
    try:
        print(_meta.load(project_root).version)
    except (FileNotFoundError, ValueError, VersionError) as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)


def _next_version() -> None:
    """Print the version the next release would carry, and nothing else.

    Bare on stdout, because the caller is a release job doing
    ``VERSION=$(just-buildit --next-version)``. Every diagnostic goes to
    stderr with a non-zero exit, so a failure can never be captured and
    pushed as a tag.
    """
    from . import _meta
    from ._version import VersionError, next_version

    project_root = Path.cwd()
    try:
        print(next_version(project_root, _meta.version_source(project_root)))
    except (FileNotFoundError, ValueError, VersionError) as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)


def _inspect() -> None:
    import sysconfig

    from . import _build, _meta
    from ._wheel import (
        _abi_tag,
        _normalize_name,
        _normalize_version,
        _platform_tag,
        _python_tag,
    )

    project_root = Path.cwd()
    try:
        config = _meta.load(project_root)
    except (FileNotFoundError, ValueError) as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)

    norm_name = _normalize_name(config.name)
    norm_version = _normalize_version(config.version)
    package = config.package or norm_name
    ext_suffix = sysconfig.get_config_var("EXT_SUFFIX") or ""
    include_dir = sysconfig.get_path("include")

    print(f"just-buildit inspect  {project_root}")
    print()
    print(f"  name:            {config.name}")
    print(f"  version:         {config.version}")
    if config.summary:
        print(f"  summary:         {config.summary}")
    if config.requires_python:
        print(f"  requires-python: {config.requires_python}")
    print(f"  package dir:     {package}")
    if config.editable_path:
        print(f"  editable_path:   {config.editable_path}")
    if config.exclude:
        print(f"  exclude:         {config.exclude}")
    print()

    # Build mode
    if config.pure:
        pure = True
        print(
            f"  build mode:      pure-Python  (src/{package}/ copied verbatim)"
        )
        print("  sources:         (none — compile nothing)")
    elif config.command is None:
        src_dir = project_root / "src" / package
        c_files = sorted(src_dir.rglob("*.c")) if src_dir.is_dir() else []
        pure = not bool(c_files)
        print(f"  build mode:      zero-config  (src/{package}/)")
        if c_files:
            print("  sources:")
            for f in c_files:
                print(f"    {f.relative_to(project_root)}")
        else:
            print("  sources:         (none — pure Python)")
    else:
        pure = False  # can't determine without running the build
        ldflags = " ".join(_build._ldflags())
        libs = _build._join(_build._python_link_flags())
        print("  build mode:      custom command")
        print(f"  command:         {config.command}")
        print("  env vars:")
        print(f"    JUST_BUILDIT_NAME        = {config.name}")
        print(f"    JUST_BUILDIT_PYTHON      = {sys.executable}")
        print(f"    JUST_BUILDIT_INCLUDE_DIR = {include_dir}")
        print("    JUST_BUILDIT_OUTPUT_DIR  = <tempdir>/output")
        print(f"    JUST_BUILDIT_EXT_SUFFIX  = {ext_suffix}")
        print(f"    JUST_BUILDIT_LDFLAGS     = {ldflags}")
        print(f"    JUST_BUILDIT_CC          = {_build._cc()}")
        if libs:
            print(f"    JUST_BUILDIT_LIBS        = {libs}")
    print()

    # Repair
    if config.pure:
        print("  repair:          skipped (pure-Python wheel)")
    elif config.repair is False:
        print("  repair:          disabled")
    elif config.repair is None:
        auto = _build._auto_repair_command()
        print(
            f"  repair:          auto -> {auto or '(none for this platform)'}"
        )
    else:
        print(f"  repair:          {config.repair}")
    if config.repair_args:
        print(f"  repair-args:     {shlex.join(config.repair_args)}")
    print()

    # Predicted wheel filename
    if pure:
        wheel_name = f"{norm_name}-{norm_version}-py3-none-any.whl"
    else:
        wheel_name = (
            f"{norm_name}-{norm_version}"
            f"-{_python_tag()}-{_abi_tag()}-{_platform_tag()}.whl"
        )
    print(f"  wheel:           {wheel_name}")
    if config.command is not None:
        print(
            "  (platform tag is pre-repair; "
            "auditwheel/delocate may upgrade it)"
        )


def _build(rest: list[str]) -> None:
    from . import build_wheel

    wheel_dir = Path(rest[0]) if rest else Path("dist")
    wheel_dir.mkdir(parents=True, exist_ok=True)

    try:
        name = build_wheel(str(wheel_dir))
        print(f"just-buildit: {wheel_dir / name}")
    except Exception as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)


def _sdist_cmd(rest: list[str]) -> None:
    from . import build_sdist

    sdist_dir = Path(rest[0]) if rest else Path("dist")
    sdist_dir.mkdir(parents=True, exist_ok=True)

    try:
        name = build_sdist(str(sdist_dir))
        print(f"just-buildit: {sdist_dir / name}")
    except Exception as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)
