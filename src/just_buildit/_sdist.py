"""
_sdist.py — build a PEP 625 source distribution (.tar.gz).

Produces {name}-{version}.tar.gz with a top-level {name}-{version}/ directory.
In a git checkout it holds the files git tracks. Anywhere else it holds every
project file except build artifacts, VCS data, and caches.
"""

from __future__ import annotations

import gzip
import io
import os
import tarfile
from pathlib import Path
from typing import TYPE_CHECKING

from ._version import _git_bytes

if TYPE_CHECKING:
    from . import _meta

_EXCLUDE_DIRS = frozenset(
    {
        ".git",
        ".hg",
        ".svn",
        "__pycache__",
        ".mypy_cache",
        ".pytest_cache",
        ".ruff_cache",
        "dist",
        "build",
        # The underscore spelling is just as conventional as `build` and was
        # missing, so an sdist built in a tree where anything had been
        # compiled swept the artifacts in. Measured on this repo: a local
        # 0.3.11 sdist carried 92 entries under `examples/`, 62 of them object
        # files, ninja logs and meson caches from `examples/*/_build/`. The
        # published one has 30, because CI builds from a fresh checkout --
        # which is exactly why the release path could not see this.
        "_build",
        ".tox",
        ".venv",
        "venv",
        "env",
    }
)
_EXCLUDE_SUFFIXES = frozenset({".pyc", ".pyo"})


def _build_epoch() -> int:
    """Return the timestamp to use for all archive entries.

    Reads SOURCE_DATE_EPOCH from the environment if set; otherwise returns the
    zip/tar minimum epoch (1980-01-01 00:00:00 UTC) for reproducible output.
    """
    raw = os.environ.get("SOURCE_DATE_EPOCH")
    if raw is not None:
        return int(raw)
    return 315532800  # 1980-01-01 00:00:00 UTC


#: Variables that point git at one repository whatever the folder. Git sets
#: them for its hooks, so a build started from a hook would otherwise list the
#: files of the repository the hook runs in, not of the project being built.
_GIT_LOCATION_VARS = frozenset(
    {
        "GIT_COMMON_DIR",
        "GIT_DIR",
        "GIT_INDEX_FILE",
        "GIT_OBJECT_DIRECTORY",
        "GIT_PREFIX",
        "GIT_WORK_TREE",
    }
)

#: How many left-out files the build names before it only counts them.
_MAX_NAMED = 10


def _git_files(project_root: Path, *args: str) -> list[Path] | None:
    """Return the files ``git ls-files *args*`` lists under project_root.

    None when git has no answer. Only regular files that exist are returned:
    the index also names files deleted from the working tree, links to
    folders, and submodules that are not checked out.
    """
    env = {k: v for k, v in os.environ.items() if k not in _GIT_LOCATION_VARS}
    out = _git_bytes(project_root, "ls-files", "-z", *args, env=env)
    if out is None:
        return None
    paths = (project_root / os.fsdecode(n) for n in out.split(b"\0") if n)
    return sorted(p for p in paths if p.is_file())


def _tracked_files(project_root: Path) -> list[Path] | None:
    """Return the files git tracks, submodules included.

    None when this is not the project's own checkout, and the caller then
    walks the folder instead:

    - A ``PKG-INFO`` says the tree is an unpacked sdist. It may sit inside an
      unrelated checkout, whose files say nothing about it.
    - ``pyproject.toml`` is not tracked, so the checkout around the project,
      if there is one, does not hold it.
    - Git is missing or refuses, for example because another user owns the
      folder. The walk can then ship files git does not track, so this case
      prints a warning.
    """
    if (project_root / "PKG-INFO").is_file():
        return None
    files = _git_files(project_root, "--cached", "--recurse-submodules")
    if files is None:
        root = project_root.resolve()
        if any((d / ".git").exists() for d in (root, *root.parents)):
            print(
                "just-buildit: warning: git could not list the tracked "
                "files, so the sdist may hold files git does not track. "
                "Run `git ls-files` in the project to see why.",
                flush=True,
            )
        return None
    return files if project_root / "pyproject.toml" in files else None


def _report_untracked(project_root: Path) -> None:
    """Name the files left out because nobody ran ``git add`` on them.

    Ignored files are left out on purpose and are not named, nor is anything
    the walk would have left out too.
    """
    others = _git_files(project_root, "--others", "--exclude-standard") or []
    walked = set(_walk_files(project_root))
    left = [
        p.relative_to(project_root).as_posix() for p in others if p in walked
    ]
    if not left:
        return
    named = ", ".join(left[:_MAX_NAMED])
    if len(left) > _MAX_NAMED:
        named += f", and {len(left) - _MAX_NAMED} more"
    print(
        f"just-buildit: warning: not in the sdist, because git does not "
        f"track them: {named}. `git add` a file to ship it.",
        flush=True,
    )


def _collect_files(project_root: Path) -> list[Path]:
    """Return the files for the sdist: the tracked ones, or else a walk."""
    tracked = _tracked_files(project_root)
    if tracked is None:
        return _walk_files(project_root)
    _report_untracked(project_root)
    return tracked


def _walk_files(project_root: Path) -> list[Path]:
    """Walk project_root, pruning excluded dirs; return every file left."""
    files = []
    for dirpath, dirs, filenames in os.walk(project_root, topdown=True):
        dirs[:] = sorted(
            d
            for d in dirs
            if d not in _EXCLUDE_DIRS and not d.endswith(".egg-info")
        )
        for name in sorted(filenames):
            path = Path(dirpath) / name
            if path.suffix in _EXCLUDE_SUFFIXES:
                continue
            files.append(path)
    return files


def build_sdist(
    project_root: Path, sdist_dir: Path, config: _meta.BuildConfig
) -> Path:
    """Build a .tar.gz source distribution. Returns the path to the archive."""
    from ._wheel import _metadata_bytes, _normalize_name, _normalize_version

    norm_name = _normalize_name(config.name)
    norm_version = _normalize_version(config.version)
    top = f"{norm_name}-{norm_version}"
    sdist_path = sdist_dir / f"{top}.tar.gz"

    pkg_info = _metadata_bytes(
        config.name,
        config.version,
        summary=config.summary,
        readme_text=config.readme_text,
        readme_content_type=config.readme_content_type,
        requires_python=config.requires_python,
        classifiers=config.classifiers or None,
        keywords=config.keywords or None,
        urls=config.urls or None,
        dependencies=config.dependencies or None,
        license=config.license,
        authors=config.authors or None,
        maintainers=config.maintainers or None,
        optional_dependencies=config.optional_dependencies or None,
    )

    mtime = _build_epoch()
    files = _collect_files(project_root)

    # PKG-INFO names each License-File; the sdist must carry it, or an
    # installer building from this sdist ships a wheel without it. That
    # happens to a license file git does not track, or, outside a checkout,
    # one under an excluded directory (build/, dist/, ...). Refuse it here
    # rather than publish the gap.
    shipped = {f.relative_to(project_root).as_posix() for f in files}
    missing = [p for p in config.license.paths if p not in shipped]
    if missing:
        raise ValueError(
            "license file(s) "
            + ", ".join(missing)
            + " would not be in the sdist: git does not track them, or they "
            "sit under a directory the sdist excludes. `git add` them, move "
            "them, or name others in license-files."
        )

    # Not `tarfile.open(path, "w:gz")`: that writes the time of the build into
    # the gzip header, so no two sdists would be the same file.
    with open(sdist_path, "wb") as raw, gzip.GzipFile(
        filename="", fileobj=raw, mode="wb", mtime=mtime
    ) as gz, tarfile.open(fileobj=gz, mode="w") as tf:
        # PKG-INFO first (convention)
        info = tarfile.TarInfo(f"{top}/PKG-INFO")
        info.size = len(pkg_info)
        info.mtime = mtime
        tf.addfile(info, io.BytesIO(pkg_info))

        for file_path in files:
            rel = file_path.relative_to(project_root)
            data = file_path.read_bytes()
            # as_posix: tar member names are always '/'-separated.
            ti = tarfile.TarInfo(name=f"{top}/{rel.as_posix()}")
            ti.size = len(data)
            ti.mtime = mtime
            ti.mode = 0o644
            tf.addfile(ti, io.BytesIO(data))

    print(f"just-buildit: wrote sdist -> {sdist_path}", flush=True)
    return sdist_path
