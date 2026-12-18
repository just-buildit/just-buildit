"""
gh-135: license files reach the wheel and the sdist (PEP 639).

A wheel built by just-buildit used to carry no license file whatever
``[project] license`` said: ``license-files`` was never read, and even
``license = {file = ...}`` wrote only a ``License-File`` line into METADATA,
with no file behind it. A project compiling third-party code into its wheel
(doppler-dsp/doppler#3753) could not ship the notices its vendored code's
licenses require.

These tests build real distributions and read them back, because the defect
was a header present with nothing behind it: METADATA alone cannot show it.
"""

from __future__ import annotations

import os
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path

SRC = Path(__file__).parent.parent / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))

import just_buildit
from just_buildit import _meta

_TAIL = "[tool.just-buildit]\npure = true\nrepair = false\n"


def _project(tmp: Path, toml: str, files: dict[str, str]) -> Path:
    """A pure project in tmp with the given pyproject body and extra files."""
    (tmp / "pyproject.toml").write_text(
        '[project]\nname="pkg"\nversion="1.0"\n' + toml + _TAIL
    )
    src = tmp / "src" / "pkg"
    src.mkdir(parents=True)
    (src / "__init__.py").write_text("")
    for rel, text in files.items():
        path = tmp / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    return tmp


class _InProject:
    def __init__(self, root: Path) -> None:
        self.root = root

    def __enter__(self) -> Path:
        self.orig = os.getcwd()
        os.chdir(self.root)
        return self.root

    def __exit__(self, *exc: object) -> None:
        os.chdir(self.orig)


def _wheel(root: Path) -> dict[str, bytes]:
    out = root / "dist"
    out.mkdir(exist_ok=True)
    with _InProject(root):
        name = just_buildit.build_wheel(str(out))
    with zipfile.ZipFile(out / name) as zf:
        return {n: zf.read(n) for n in zf.namelist()}


def _sdist(root: Path) -> dict[str, bytes]:
    out = root / "sdist-out"
    out.mkdir(exist_ok=True)
    with _InProject(root):
        name = just_buildit.build_sdist(str(out))
    with tarfile.open(out / name) as tf:
        return {
            m.name.split("/", 1)[1]: tf.extractfile(m).read()
            for m in tf.getmembers()
            if m.isfile()
        }


def _metadata(members: dict[str, bytes]) -> str:
    name = next(n for n in members if n.endswith(".dist-info/METADATA"))
    return members[name].decode()


DI = "pkg-1.0.dist-info"


class TestWheelCarriesLicenseFiles(unittest.TestCase):
    def test_license_files_globs_ship_every_match(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _project(
                Path(tmp),
                'license = "MIT AND BSD-3-Clause"\n'
                'license-files = ["LICENSE", "third_party/*/LICENSE*"]\n',
                {
                    "LICENSE": "ours\n",
                    "third_party/fft/LICENSE": "fft notice\n",
                    "third_party/json/LICENSE.txt": "json notice\n",
                },
            )
            wheel = _wheel(root)
            self.assertEqual(wheel[f"{DI}/licenses/LICENSE"], b"ours\n")
            self.assertEqual(
                wheel[f"{DI}/licenses/third_party/fft/LICENSE"],
                b"fft notice\n",
            )
            self.assertEqual(
                wheel[f"{DI}/licenses/third_party/json/LICENSE.txt"],
                b"json notice\n",
            )
            meta = _metadata(wheel)
            self.assertIn("Metadata-Version: 2.4", meta)
            self.assertIn("License-Expression: MIT AND BSD-3-Clause", meta)
            for path in (
                "LICENSE",
                "third_party/fft/LICENSE",
                "third_party/json/LICENSE.txt",
            ):
                self.assertIn(f"License-File: {path}", meta)
            record = wheel[f"{DI}/RECORD"].decode()
            self.assertIn(f"{DI}/licenses/third_party/fft/LICENSE,", record)

    def test_legacy_file_table_ships_the_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _project(
                Path(tmp),
                '[project.license]\nfile = "COPYING.txt"\n',
                {"COPYING.txt": "gpl\n"},
            )
            wheel = _wheel(root)
            self.assertEqual(wheel[f"{DI}/licenses/COPYING.txt"], b"gpl\n")
            self.assertIn("License-File: COPYING.txt", _metadata(wheel))

    def test_default_globs_ship_a_root_license(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _project(
                Path(tmp), 'license = "MIT"\n', {"LICENSE.md": "ours\n"}
            )
            wheel = _wheel(root)
            self.assertIn(f"{DI}/licenses/LICENSE.md", wheel)

    def test_empty_license_files_opts_out_of_the_default(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _project(
                Path(tmp),
                'license = "MIT"\nlicense-files = []\n',
                {"LICENSE": "ours\n"},
            )
            wheel = _wheel(root)
            self.assertFalse(any("/licenses/" in n for n in wheel))
            self.assertNotIn("License-File:", _metadata(wheel))

    def test_text_table_is_the_legacy_license_field(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _project(
                Path(tmp), '[project.license]\ntext = "Proprietary"\n', {}
            )
            meta = _metadata(_wheel(root))
            self.assertIn("License: Proprietary", meta)
            self.assertNotIn("License-Expression:", meta)
            self.assertIn("Metadata-Version: 2.1", meta)

    def test_prepare_metadata_dist_info_holds_the_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _project(
                Path(tmp),
                'license = "MIT"\nlicense-files = ["NOTICES/*"]\n',
                {"NOTICES/a.txt": "a\n"},
            )
            meta_dir = root / "meta"
            meta_dir.mkdir()
            with _InProject(root):
                name = just_buildit.prepare_metadata_for_build_wheel(
                    str(meta_dir)
                )
            self.assertEqual(
                (
                    meta_dir / name / "licenses" / "NOTICES" / "a.txt"
                ).read_text(),
                "a\n",
            )


class TestSdistCarriesLicenseFiles(unittest.TestCase):
    def test_sdist_holds_each_file_and_names_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _project(
                Path(tmp),
                'license = "MIT"\n'
                'license-files = ["LICENSE", "THIRD_PARTY_NOTICES"]\n',
                {"LICENSE": "ours\n", "THIRD_PARTY_NOTICES": "theirs\n"},
            )
            sdist = _sdist(root)
            self.assertEqual(sdist["THIRD_PARTY_NOTICES"], b"theirs\n")
            pkg_info = sdist["PKG-INFO"].decode()
            self.assertIn("License-File: LICENSE", pkg_info)
            self.assertIn("License-File: THIRD_PARTY_NOTICES", pkg_info)

    def test_license_under_an_excluded_dir_is_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = _project(
                Path(tmp),
                'license = "MIT"\nlicense-files = ["build/LICENSE"]\n',
                {"build/LICENSE": "x\n"},
            )
            with self.assertRaisesRegex(ValueError, "build/LICENSE"):
                _sdist(root)


class TestRefusals(unittest.TestCase):
    def _load(self, toml: str, files: dict[str, str]) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "pyproject.toml").write_text(
                '[project]\nname="pkg"\nversion="1.0"\n' + toml
            )
            for rel, text in files.items():
                (root / rel).parent.mkdir(parents=True, exist_ok=True)
                (root / rel).write_text(text)
            _meta.load(root)

    def test_pattern_matching_nothing(self):
        with self.assertRaisesRegex(ValueError, "matches no file"):
            self._load('license-files = ["NOTICE"]\n', {})

    def test_pattern_leaving_the_project(self):
        with self.assertRaisesRegex(ValueError, "relative to the project"):
            self._load('license-files = ["../LICENSE"]\n', {})

    def test_license_files_beside_a_table(self):
        with self.assertRaisesRegex(ValueError, "license-files"):
            self._load(
                'license = {text = "MIT"}\nlicense-files = ["LICENSE"]\n',
                {"LICENSE": "x\n"},
            )

    def test_legacy_file_that_is_missing(self):
        with self.assertRaisesRegex(ValueError, "does not exist"):
            self._load('license = {file = "LICENSE"}\n', {})

    def test_license_classifier_beside_an_expression(self):
        with self.assertRaisesRegex(ValueError, "PyPI rejects"):
            self._load(
                'license = "MIT"\nclassifiers = '
                '["License :: OSI Approved :: MIT License"]\n',
                {},
            )


if __name__ == "__main__":
    unittest.main(verbosity=2)
