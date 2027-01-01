"""
gh-158, gh-159: the sdist is the tracked tree, and the same file every time.

Each test builds a real sdist from a real folder and reads the archive back.
A published sdist comes from a fresh checkout, where every file is tracked, so
only a dirty working tree can show what these guard.
"""

import contextlib
import io
import os
import subprocess
import sys
import tarfile
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

SRC = Path(__file__).parent.parent / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))

from just_buildit import _meta, _sdist

TOML = (
    '[build-system]\nrequires = ["just-buildit"]\n'
    'build-backend = "just_buildit"\n\n'
    '[project]\nname = "demo"\nversion = "0.1.0"\n\n'
    "[tool.just-buildit]\npure = true\n"
)
TRACKED = {".gitignore", "pyproject.toml", "src/demo/__init__.py"}


def _git(root: Path, *args: str) -> None:
    """Run git with no identity or settings from the machine."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    subprocess.run(
        [
            "git",
            "-c",
            "user.name=t",
            "-c",
            "user.email=t@example.invalid",
            "-c",
            "protocol.file.allow=always",
            *args,
        ],
        cwd=root,
        check=True,
        capture_output=True,
        env=env,
    )


def _write(root: Path) -> None:
    """Write the three source files of the demo project."""
    (root / "src" / "demo").mkdir(parents=True)
    (root / "src" / "demo" / "__init__.py").write_text("x = 1\n")
    (root / "pyproject.toml").write_text(TOML)
    (root / ".gitignore").write_text("outputs/\n*.log\n")


def _repo(root: Path) -> Path:
    """Write the demo project into *root* and commit it."""
    root.mkdir(parents=True, exist_ok=True)
    _write(root)
    _git(root, "init", "-q")
    _git(root, "add", "-A")
    _git(root, "commit", "-qm", "init")
    return root


def _build(root: Path, out: Path) -> "tuple[set[str], str]":
    """Build an sdist; return its member names and what the build printed."""
    out.mkdir(parents=True, exist_ok=True)
    said = io.StringIO()
    with contextlib.redirect_stdout(said):
        archive = _sdist.build_sdist(root, out, _meta.load(root))
    with tarfile.open(archive) as tf:
        names = [n.split("/", 1)[1] for n in tf.getnames()]
    assert len(names) == len(set(names)), names
    return set(names), said.getvalue()


class TestTrackedTree(unittest.TestCase):
    def setUp(self) -> None:
        tmp = TemporaryDirectory(prefix="jb158-")
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name).resolve()
        self.root = self.tmp / "proj"
        self.out = self.tmp / "out"

    def test_ignored_and_untracked_files_stay_out(self) -> None:
        _repo(self.root)
        (self.root / "outputs").mkdir()
        (self.root / "outputs" / "big.bin").write_text("big")
        (self.root / "debug.log").write_text("log")
        (self.root / "src" / "demo" / "new.py").write_text("y = 2\n")
        names, said = _build(self.root, self.out)
        self.assertEqual(names, TRACKED | {"PKG-INFO"})
        # The forgotten `git add` is named; what is ignored is not.
        self.assertIn("src/demo/new.py", said)
        self.assertNotIn("debug.log", said)
        self.assertNotIn("big.bin", said)

    def test_a_clean_checkout_says_nothing(self) -> None:
        _repo(self.root)
        self.assertNotIn("warning", _build(self.root, self.out)[1])

    def test_an_earlier_sdist_is_not_packed(self) -> None:
        _repo(self.root)
        _build(self.root, self.root / "dist1")
        names, _ = _build(self.root, self.root / "dist1")
        self.assertEqual(names, TRACKED | {"PKG-INFO"})

    def test_many_untracked_files_are_counted(self) -> None:
        _repo(self.root)
        for i in range(13):
            (self.root / f"n{i:02}.txt").write_text("")
        said = _build(self.root, self.out)[1]
        self.assertIn("n09.txt, and 3 more", said)
        self.assertNotIn("n10.txt", said)

    def test_a_tracked_folder_with_an_excluded_name_ships(self) -> None:
        _repo(self.root)
        (self.root / "env").mkdir()
        (self.root / "env" / "a b é.txt").write_text("")
        _git(self.root, "add", "-A")
        names, _ = _build(self.root, self.out)
        self.assertIn("env/a b é.txt", names)

    def test_a_file_deleted_but_still_tracked_is_skipped(self) -> None:
        _repo(self.root)
        (self.root / ".gitignore").unlink()
        names, _ = _build(self.root, self.out)
        self.assertNotIn(".gitignore", names)

    def test_a_submodule_ships_its_files(self) -> None:
        lib = self.tmp / "lib"
        lib.mkdir()
        (lib / "lib.c").write_text("int x;\n")
        _git(lib, "init", "-q")
        _git(lib, "add", "-A")
        _git(lib, "commit", "-qm", "init")
        _repo(self.root)
        _git(self.root, "submodule", "add", "-q", lib.as_posix(), "vendor")
        names, _ = _build(self.root, self.out)
        self.assertIn("vendor/lib.c", names)

    def test_a_project_in_a_folder_of_the_checkout(self) -> None:
        top = self.tmp / "mono"
        (top / "pkg").mkdir(parents=True)
        _write(top / "pkg")
        (top / "other.txt").write_text("")
        _git(top, "init", "-q")
        _git(top, "add", "-A")
        (top / "pkg" / "debug.log").write_text("log")
        names, _ = _build(top / "pkg", self.out)
        self.assertEqual(names, TRACKED | {"PKG-INFO"})

    def test_a_build_started_from_another_repos_hook(self) -> None:
        """Git sets GIT_DIR for a hook; it names the hook's repository."""
        other = _repo(self.tmp / "other")
        (other / "theirs.txt").write_text("")
        _git(other, "add", "-A")
        _repo(self.root)
        (self.root / "mine.txt").write_text("")
        _git(self.root, "add", "-A")
        with mock.patch.dict(os.environ, {"GIT_DIR": str(other / ".git")}):
            names, _ = _build(self.root, self.out)
        self.assertEqual(names, TRACKED | {"PKG-INFO", "mine.txt"})

    def test_an_untracked_license_is_refused_with_the_way_out(self) -> None:
        _repo(self.root)
        (self.root / "LICENSE").write_text("mine\n")
        with self.assertRaisesRegex(ValueError, "LICENSE.*git add"):
            _build(self.root, self.out)


class TestOutsideACheckout(unittest.TestCase):
    """Where git cannot answer for the project, the folder is walked."""

    def setUp(self) -> None:
        tmp = TemporaryDirectory(prefix="jb158-")
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name).resolve()

    def test_an_unpacked_sdist_inside_another_checkout(self) -> None:
        outer = _repo(self.tmp / "outer")
        archive_dir = self.tmp / "out"
        _build(outer, archive_dir)
        with tarfile.open(next(archive_dir.glob("*.tar.gz"))) as tf:
            tf.extractall(outer / "outputs")
        inner = next((outer / "outputs").iterdir())
        # Tracked by the outer checkout, which still does not own the tree.
        _git(outer, "add", "-f", "outputs")
        (inner / "extra.txt").write_text("")
        files = {
            p.relative_to(inner).as_posix()
            for p in _sdist._collect_files(inner)
        }
        self.assertEqual(files, TRACKED | {"PKG-INFO", "extra.txt"})

    def test_a_project_the_checkout_around_it_does_not_track(self) -> None:
        outer = _repo(self.tmp / "outer")
        inner = outer / "outputs" / "proj"
        inner.mkdir(parents=True)
        _write(inner)
        names, _ = _build(inner, self.tmp / "out")
        self.assertEqual(names, TRACKED | {"PKG-INFO"})

    def test_git_that_cannot_answer_is_a_warning(self) -> None:
        root = _repo(self.tmp / "proj")
        with mock.patch.object(_sdist, "_git_bytes", return_value=None):
            names, said = _build(root, self.tmp / "out")
        self.assertEqual(names, TRACKED | {"PKG-INFO"})
        self.assertIn("git could not list the tracked files", said)


class TestReproducible(unittest.TestCase):
    """gh-159: the gzip header's time is the archive's, not the clock's."""

    def _header_time(self, epoch: "str | None") -> "tuple[int, bytes]":
        with TemporaryDirectory(prefix="jb159-") as tmp:
            root = _repo(Path(tmp).resolve() / "proj")
            out = Path(tmp) / "out"
            with mock.patch.dict(os.environ):
                os.environ.pop("SOURCE_DATE_EPOCH", None)
                if epoch is not None:
                    os.environ["SOURCE_DATE_EPOCH"] = epoch
                _build(root, out)
            data = next(out.glob("*.tar.gz")).read_bytes()
            return int.from_bytes(data[4:8], "little"), data

    def test_the_default_time(self) -> None:
        self.assertEqual(self._header_time(None)[0], 315532800)

    def test_source_date_epoch(self) -> None:
        self.assertEqual(self._header_time("1700000000")[0], 1700000000)

    def test_two_builds_are_the_same_bytes(self) -> None:
        with mock.patch("time.time", return_value=1.0):
            first = self._header_time(None)[1]
        self.assertEqual(first, self._header_time(None)[1])


if __name__ == "__main__":
    unittest.main(verbosity=2)
