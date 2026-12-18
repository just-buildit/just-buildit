"""
_meta.py — parse pyproject.toml for just-buildit.

Extracts:
  - project.name
  - project.version             (or `dynamic = ["version"]` +
                                  tool.just-buildit.version-from; see _version)
  - project.description           (optional -> METADATA Summary)
  - project.readme                (optional -> METADATA Description
                                    + content-type)
  - project.requires-python       (optional -> METADATA Requires-Python)
  - project.license               (optional -> METADATA
                                    License-Expression / License)
  - project.license-files         (optional, PEP 639 -> License-File, and
                                    each file in .dist-info/licenses/)
  - project.authors               (optional -> METADATA Author /
                                    Author-email)
  - project.maintainers           (optional -> METADATA Maintainer /
                                    Maintainer-email)
  - project.dependencies          (optional -> METADATA Requires-Dist)
  - project.optional-dependencies (optional -> METADATA Provides-Extra
                                    + Requires-Dist)
  - tool.just-buildit.command        (optional; omit for zero-config
                                       src/{name}/ default)
  - tool.just-buildit.pure           (optional; True = pure-Python: copy
                                       src/{name}/ verbatim, compile nothing)
  - tool.just-buildit.repair         (optional; auto-detected if omitted,
                                       False to skip)
  - tool.just-buildit.editable_path  (optional; src root for .pth editable
                                       installs; defaults to src/ if present)
  - tool.just-buildit.version-from   (optional; "vcs" to derive the version
                                       from git/PKG-INFO instead of a literal)
"""

from __future__ import annotations

from . import _version

try:
    import tomllib
except ModuleNotFoundError:  # Python < 3.11 has no stdlib tomllib
    from ._vendor import tomli as tomllib

from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Literal

_CONTENT_TYPES = {
    ".md": "text/markdown",
    ".rst": "text/x-rst",
    ".txt": "text/plain",
}


@dataclass
class BuildConfig:
    name: str
    version: str
    command: str | None  # None = zero-config src/{package}/ default
    pure: bool = (
        False  # True = pure-Python: copy tree verbatim, compile nothing
    )
    repair: str | Literal[False] | None = None  # None = auto-detect
    repair_args: list[str] = field(
        default_factory=list
    )  # extra args passed to the repair command
    package: str | None = (
        None  # package dir name; defaults to normalized project name
    )
    exclude: list[str] = field(default_factory=list)
    editable_path: str | None = (
        None  # src root for .pth-file editable installs
    )
    scripts: dict[str, str] = field(default_factory=dict)
    summary: str | None = None
    readme_text: str | None = None
    readme_content_type: str | None = None
    requires_python: str | None = None
    classifiers: list[str] = field(default_factory=list)
    keywords: list[str] = field(default_factory=list)
    urls: dict[str, str] = field(default_factory=dict)
    dependencies: list[str] = field(default_factory=list)
    # PEP 621 author/maintainer/extras; PEP 639 license
    license: License = field(default_factory=lambda: License())
    authors: list[dict[str, str]] = field(default_factory=list)
    maintainers: list[dict[str, str]] = field(default_factory=list)
    optional_dependencies: dict[str, list[str]] = field(default_factory=dict)


def _read_readme(
    project_root: Path, raw: str | dict[str, Any]
) -> tuple[str | None, str | None]:
    """Return (text, content_type) from a project.readme value."""
    if isinstance(raw, str):
        path = project_root / raw
        text = path.read_text(encoding="utf-8") if path.exists() else None
        content_type = _CONTENT_TYPES.get(
            Path(raw).suffix.lower(), "text/plain"
        )
        return text, content_type
    # table form: {file = "..."} or {text = "...", content-type = "..."}
    content_type = raw.get("content-type", "text/plain")
    if "file" in raw:
        path = project_root / raw["file"]
        text = path.read_text(encoding="utf-8") if path.exists() else None
    else:
        text = raw.get("text")
    return text, content_type


# PEP 639's suggested default, used only when a project names no license
# file at all: the files a project's own license usually lives in, at its
# root. A default that matches nothing is not an error; a pattern the author
# wrote is.
_DEFAULT_LICENSE_GLOBS = ("LICEN[CS]E*", "COPYING*", "NOTICE*", "AUTHORS*")


@dataclass
class License:
    """What ``[project] license`` and ``license-files`` say, resolved.

    ``expression`` is a PEP 639 SPDX expression (``license = "MIT"``),
    written as ``License-Expression``. ``text`` is the legacy free-text form
    (``license = {text = "..."}``), written as ``License``. ``files`` is every
    license file the distribution carries, as ``(path, bytes)`` with ``path``
    relative to the project root and ``/``-separated: the wheel copies each
    to ``.dist-info/licenses/<path>``, and both METADATA and PKG-INFO name
    each in a ``License-File`` line.
    """

    expression: str | None = None
    text: str | None = None
    files: list[tuple[str, bytes]] = field(default_factory=list)

    @property
    def paths(self) -> list[str]:
        return [path for path, _ in self.files]


def _glob_license_files(
    project_root: Path, patterns: list[str], *, required: bool
) -> list[str]:
    """Expand license-file globs to sorted, unique project-relative paths.

    PEP 639: patterns are relative to the project root, ``/``-separated, and
    may not be absolute or reach outside it; "build tools MUST raise an error
    if any individual user-specified pattern does not match at least one
    file". ``required`` is False only for the built-in default.
    """
    root = project_root.resolve()
    found: set[str] = set()
    for pattern in patterns:
        if not isinstance(pattern, str) or not pattern:
            raise ValueError(
                "[project] license-files must be a list of glob strings, "
                f"got {pattern!r}."
            )
        if (
            pattern.startswith("/")
            or "\\" in pattern
            or ".." in pattern.split("/")
        ):
            raise ValueError(
                f"[project] license-files pattern {pattern!r} must be "
                "relative to the project root, '/'-separated, with no "
                "'..' (PEP 639)."
            )
        matched = sorted(
            path.relative_to(root).as_posix()
            for path in root.glob(pattern)
            if path.is_file()
        )
        if required and not matched:
            raise ValueError(
                f"[project] license-files pattern {pattern!r} matches no "
                f"file under {project_root}. PEP 639 requires every pattern "
                "to match at least one file: fix the pattern or add the file."
            )
        found.update(matched)
    return sorted(found)


def _parse_license(project: dict[str, Any], project_root: Path) -> License:
    """Resolve ``[project] license`` and ``license-files`` (PEP 621, 639).

    - ``license = "MIT"``: an SPDX expression, ``License-Expression``.
    - ``license = {text = "..."}``: legacy free text, ``License``.
    - ``license = {file = "LICENSE"}``: legacy; that one file ships.
    - ``license-files = ["LICENSE", "NOTICES/*"]``: every match ships.

    With neither a ``{file}`` nor ``license-files``, the files PEP 639
    suggests by default (``LICENSE*``, ``COPYING*``, ``NOTICE*``,
    ``AUTHORS*`` at the root) ship, so a project that never said where its
    license is still distributes it. ``license-files = []`` opts out.

    PEP 639 forbids ``license-files`` beside a table-valued ``license``; that
    is refused, as is a legacy ``{file}`` naming a file that does not exist.
    """
    raw = project.get("license")
    patterns = project.get("license-files")
    out = License()
    paths: list[str] = []

    if isinstance(raw, dict) and patterns is not None:
        raise ValueError(
            "[project] license is a table but license-files is also set; "
            "PEP 639 allows license-files only with an SPDX license string. "
            'Write license = "<SPDX expression>" and list every file in '
            "license-files."
        )
    if isinstance(raw, str):
        out.expression = raw
    elif isinstance(raw, dict):
        out.text = raw.get("text") or None
        if "file" in raw:
            path = project_root / raw["file"]
            if not path.is_file():
                raise ValueError(
                    f"[project] license = {{file = {raw['file']!r}}} names "
                    f"a file that does not exist under {project_root}."
                )
            paths = [Path(raw["file"]).as_posix()]
    elif raw is not None:
        raise ValueError(
            "[project] license must be an SPDX string or a table, "
            f"not {type(raw).__name__}."
        )

    if patterns is not None:
        if not isinstance(patterns, list):
            raise ValueError(
                "[project] license-files must be a list of glob strings, "
                f"not {type(patterns).__name__}."
            )
        paths = _glob_license_files(project_root, patterns, required=True)
    elif not paths:
        paths = _glob_license_files(
            project_root, list(_DEFAULT_LICENSE_GLOBS), required=False
        )

    out.files = [(p, (project_root / p).read_bytes()) for p in paths]
    return out


def _refuse_license_classifiers(
    license: License, classifiers: list[str]
) -> None:
    """Refuse ``License ::`` classifiers beside an SPDX expression.

    PEP 639 deprecates them in favour of ``License-Expression``, and PyPI
    rejects an upload carrying both, so this fails at build time rather than
    at upload.
    """
    if not license.expression:
        return
    stale = [c for c in classifiers if c.startswith("License ::")]
    if stale:
        raise ValueError(
            f"[project] license = {license.expression!r} is an SPDX "
            "expression, so its classifiers may not also name a license "
            "(PEP 639; PyPI rejects the upload). Remove: "
            + ", ".join(repr(c) for c in stale)
        )


def _resolve_version(
    project_root: Path, project: dict[str, Any], jb: dict[str, Any]
) -> str:
    """``[project] version``, derived when it is listed in ``dynamic``.

    gh-28. PEP 621 allows ``version`` in ``dynamic`` precisely so a back-end
    can compute it, which is the only way to stop the version being a
    hand-edited literal that every commit must bump.

    The three refusals here are the specification's, not house style:

    - ``name`` in ``dynamic`` — "A build back-end MUST raise an error if the
      metadata specifies ``name`` in ``dynamic``."
    - a key given statically *and* listed in ``dynamic`` — "Build back-ends
      MUST raise an error". (The exception the spec grants for list- and
      table-valued keys, which a back-end may append to, does not reach
      ``version``.)
    - listed in ``dynamic`` but underivable — see `_version.resolve`, which
      raises rather than inventing a placeholder.

    A project that says nothing about ``dynamic`` takes the same path it
    always did, so every existing project is unaffected.
    """
    dynamic = project.get("dynamic") or []
    if not isinstance(dynamic, list):
        raise ValueError(
            "[project] dynamic must be a list of field names, "
            f"not {type(dynamic).__name__}."
        )

    if "name" in dynamic:
        raise ValueError(
            "[project] dynamic lists 'name', which PEP 621 does not allow: "
            "a project's name can never be computed by the build back-end."
        )

    version = project.get("version")

    if "version" not in dynamic:
        if not version:
            raise ValueError(
                "[project] version is required in pyproject.toml.\n"
                "Either set it, or list it in [project] dynamic and add "
                '[tool.just-buildit] version-from = "vcs" to derive it.'
            )
        return str(version)

    if version is not None:
        raise ValueError(
            "[project] gives version both statically and in 'dynamic'. "
            "PEP 621 allows one or the other: remove the literal to derive "
            "it, or drop 'version' from dynamic to keep it."
        )

    return _version.resolve(project_root, jb.get("version-from"))


def _load_toml(project_root: Path) -> dict:
    """Parse ``pyproject.toml``, or say plainly that there is none.

    Shared so `load` and `version_source` cannot disagree about where the file
    is or what a missing one means.
    """
    toml_path = project_root / "pyproject.toml"
    if not toml_path.exists():
        raise FileNotFoundError(f"No pyproject.toml found in {project_root}")

    with toml_path.open("rb") as f:
        return tomllib.load(f)


def version_source(project_root: Path) -> str | None:
    """``[tool.just-buildit] version-from``, for a DERIVED-version project.

    Deliberately narrow: it answers only for a project that lists ``version``
    in ``[project] dynamic``, and refuses otherwise. A project carrying a
    literal version has no derivation scheme to report, and guessing which
    digit its next release bumps is precisely the decision a tool cannot make
    -- the release runbook's one irreducibly human step.

    It reads the two keys it needs rather than going through `load`, which
    would resolve the version, read the README and parse the licence: a query
    about the next tag should not fail because the summary is malformed.
    """
    data = _load_toml(project_root)
    project = data.get("project", {})
    dynamic = project.get("dynamic") or []
    if not isinstance(dynamic, list) or "version" not in dynamic:
        literal = project.get("version")
        raise ValueError(
            "this project does not derive its version, so there is no next "
            "version to compute.\n"
            + (
                f"[project] version is the literal {literal!r}, and which "
                "digit the next release bumps is a decision, not a fact "
                "about the repository.\n"
                if literal
                else ""
            )
            + "--next-version answers for a project that lists 'version' in "
            '[project] dynamic with [tool.just-buildit] version-from = "vcs".'
        )
    return data.get("tool", {}).get("just-buildit", {}).get("version-from")


def load(project_root: Path) -> BuildConfig:
    data = _load_toml(project_root)

    project = data.get("project", {})

    name = project.get("name")
    if not name:
        raise ValueError("[project] name is required in pyproject.toml")

    jb = data.get("tool", {}).get("just-buildit", {})

    version = _resolve_version(project_root, project, jb)

    command = (
        jb.get("command") or None
    )  # None -> zero-config src/{package}/ default
    pure = bool(
        jb.get("pure", False)
    )  # pure-Python: copy tree verbatim, no compile
    if pure and command:
        raise ValueError(
            "[tool.just-buildit] sets both 'pure' and 'command'.\n"
            "'pure' means compile nothing — drop 'command', or drop 'pure'."
        )
    package = (
        jb.get("package") or None
    )  # override package dir name for src/ lookup
    editable_path = (
        jb.get("editable_path") or None
    )  # src root for .pth editable installs
    scripts = project.get("scripts", {})
    exclude = jb.get("exclude", [])

    repair: str | Literal[False] | None
    if "repair" not in jb:
        repair = None  # auto-detect
    elif jb["repair"] is False:
        repair = False  # explicitly disabled
    else:
        repair = str(jb["repair"])

    raw_repair_args = jb.get("repair-args", [])
    if isinstance(raw_repair_args, str):
        import shlex

        repair_args = shlex.split(raw_repair_args)
    else:
        repair_args = list(raw_repair_args)

    readme_text, readme_content_type = None, None
    raw_readme = project.get("readme")
    if raw_readme:
        readme_text, readme_content_type = _read_readme(
            project_root, raw_readme
        )

    license = _parse_license(project, project_root)
    _refuse_license_classifiers(license, project.get("classifiers", []))

    return BuildConfig(
        name=name,
        version=version,
        command=command,
        pure=pure,
        repair=repair,
        repair_args=repair_args,
        package=package,
        exclude=exclude,
        editable_path=editable_path,
        scripts=scripts,
        summary=project.get("description") or None,
        readme_text=readme_text,
        readme_content_type=readme_content_type,
        requires_python=project.get("requires-python") or None,
        classifiers=project.get("classifiers", []),
        keywords=project.get("keywords", []),
        urls=project.get("urls", {}),
        dependencies=project.get("dependencies", []),
        license=license,
        authors=project.get("authors", []),
        maintainers=project.get("maintainers", []),
        optional_dependencies=project.get("optional-dependencies", {}),
    )
