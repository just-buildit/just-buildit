# Examples

Each example below is a folder in the repository. You need Python and a C
compiler, then the same commands work everywhere:

```sh
git clone https://github.com/just-buildit/just-buildit
cd just-buildit
pip install ./examples/make
python -c "import add; print(add.add(1, 2))"
```

Every example installs this way. Which one to copy depends on where your
project has to build.

## Pick a setup

**One setup for every platform.** It needs Python and a C compiler, and nothing
else on Linux, macOS or Windows:

| Your project                                 | Copy                                                                                                                      |
| :------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------ |
| C files in one folder                        | [`make`](#zero-config), which despite its name needs no `make` and no build command                                       |
| Several extensions, or Python and C together | [`mixed`](#mixed-pure-python-c-extension) or [`nested`](#nested-packages-with-multiple-extensions): a short Python script |

**The best fit for your platform.** Choose one of these when you build on fewer
platforms, or already use the tool:

| You use                       | Copy                                                                                     |
| :---------------------------- | :--------------------------------------------------------------------------------------- |
| Linux or macOS                | [`makefile`](#makefile): `make` is there with the compiler                               |
| Windows only                  | the first row above: nothing to add. For your own Makefile with MSVC's flags, `clang-cl` |
| CMake or Meson                | `cmake` or `meson`                                                                       |
| `make`, for the same projects | `cmake-make`, `meson-make`, `mixed-make` or `nested-make`                                |
| Bazel                         | `bazel`                                                                                  |

The Makefiles build on Windows too, once you install `make`.

## Get a C compiler

### Linux

You probably have one. If not, on Debian or Ubuntu:

```sh
sudo apt install build-essential
```

### macOS

```sh
xcode-select --install
```

### Windows

Run the line for your Python, once. It installs Microsoft's Build Tools with
the clang-cl compiler, several gigabytes.

Most PCs (x64):

```powershell
winget install Microsoft.VisualStudio.BuildTools --override "--passive --wait --includeRecommended --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.Llvm.Clang --add Microsoft.VisualStudio.Component.VC.Tools.x86.x64"
```

Windows on ARM (ARM64):

```powershell
winget install Microsoft.VisualStudio.BuildTools --override "--passive --wait --includeRecommended --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.Llvm.Clang --add Microsoft.VisualStudio.Component.VC.Tools.ARM64"
```

Then any window works, PowerShell or Command Prompt. just-buildit finds the
compiler and sets it up for your Python's architecture; there is no Developer
PowerShell to open. If Visual Studio or the Build Tools are installed already,
add *C++ Clang Compiler for Windows* in the Visual Studio Installer instead.

______________________________________________________________________

## Zero config

No build command needed — just-buildit discovers `src/add/add.c` and
compiles it automatically.

**Requires:** a C compiler

[Browse `examples/make/`](https://github.com/just-buildit/just-buildit/tree/main/examples/make)

```sh
pip install ./examples/make
python -c "import add; print(add.add(1, 2))"
```

**`pyproject.toml`**

```toml
--8<-- "examples/make/pyproject.toml"
```

**`src/add/add.c`**

```c
--8<-- "examples/make/src/add/add.c"
```

______________________________________________________________________

## Makefile

You already write Makefiles? Keep yours: just-buildit runs it and hands it the
compiler, flags and file name.

**Requires:** a C compiler and `make`. Linux and macOS have `make` with the
compiler; on Windows, run
`winget install ezwinports.make`. The examples need nothing else. If your own
Makefile uses `cp` or `mkdir -p`, it needs those on `PATH` too; Git for Windows
has them.

[Browse `examples/makefile/`](https://github.com/just-buildit/just-buildit/tree/main/examples/makefile)

```sh
pip install ./examples/makefile
python -c "import add; print(add.add(1, 2))"
```

**`pyproject.toml`**

```toml
--8<-- "examples/makefile/pyproject.toml"
```

**`Makefile`**

```makefile
--8<-- "examples/makefile/Makefile"
```

**`src/add/add.c`** — same as the zero-config example above.

______________________________________________________________________

## CMake

**Requires:** a C compiler. `pip` fetches CMake and Ninja for the build.

[Browse `examples/cmake/`](https://github.com/just-buildit/just-buildit/tree/main/examples/cmake)

```sh
pip install ./examples/cmake
python -c "import add; print(add.add(3, 4))"
```

**`pyproject.toml`**

```toml
--8<-- "examples/cmake/pyproject.toml"
```

**`build.cmake`**

```cmake
--8<-- "examples/cmake/build.cmake"
```

**`CMakeLists.txt`**

```cmake
--8<-- "examples/cmake/CMakeLists.txt"
```

**`src/add.c`**

```c
--8<-- "examples/cmake/src/add.c"
```

**Prefer `make`?** The same project, driven by a Makefile:

```sh
pip install ./examples/cmake-make
```

**`Makefile`**

```makefile
--8<-- "examples/cmake-make/Makefile"
```

______________________________________________________________________

## Meson

**Requires:** a C compiler. `pip` fetches Meson and Ninja for the build.

[Browse `examples/meson/`](https://github.com/just-buildit/just-buildit/tree/main/examples/meson)

```sh
pip install ./examples/meson
python -c "import add; print(add.add(5, 6))"
```

**`pyproject.toml`**

```toml
--8<-- "examples/meson/pyproject.toml"
```

**`build_ext.py`**

```python
--8<-- "examples/meson/build_ext.py"
```

**`meson.build`**

```python
--8<-- "examples/meson/meson.build"
```

**`meson_options.txt`**

```python
--8<-- "examples/meson/meson_options.txt"
```

**`src/add.c`** — same as the CMake example above.

**Prefer `make`?** The same project, driven by a Makefile:

```sh
pip install ./examples/meson-make
```

**`Makefile`**

```makefile
--8<-- "examples/meson-make/Makefile"
```

______________________________________________________________________

## Mixed pure Python + C extension

A package (`calc`) where `__init__.py` is pure Python and `_core` is a C
extension. Both ship in the same wheel from a single `$JUST_BUILDIT_OUTPUT_DIR`.

**Requires:** a C compiler

[Browse `examples/mixed/`](https://github.com/just-buildit/just-buildit/tree/main/examples/mixed)

```sh
pip install ./examples/mixed
python -c "import calc; print(calc.add_and_multiply(3, 4))"
```

**Layout**

```
src/calc/
    __init__.py      # pure Python
    _core.c          # C extension
```

**`pyproject.toml`**

```toml
--8<-- "examples/mixed/pyproject.toml"
```

**`build_ext.py`**

```python
--8<-- "examples/mixed/build_ext.py"
```

**`src/calc/__init__.py`**

```python
--8<-- "examples/mixed/src/calc/__init__.py"
```

**`src/calc/_core.c`**

```c
--8<-- "examples/mixed/src/calc/_core.c"
```

**Prefer `make`?** The same project, driven by a Makefile:

```sh
pip install ./examples/mixed-make
```

**`Makefile`**

```makefile
--8<-- "examples/mixed-make/Makefile"
```

______________________________________________________________________

## Nested packages with multiple extensions

A package (`imagelib`) with C extensions nested at multiple directory levels.
`build_ext.py` mirrors the source tree under `$JUST_BUILDIT_OUTPUT_DIR` —
just-buildit packages the directory verbatim.

**Requires:** a C compiler

[Browse `examples/nested/`](https://github.com/just-buildit/just-buildit/tree/main/examples/nested)

```sh
pip install ./examples/nested
python -c "from imagelib import blur, encode; print(blur(100), encode(10))"
```

**Layout**

```
src/imagelib/
    __init__.py
    filters/
        __init__.py
        _blur.c
    codec/
        __init__.py
        _encode.c
```

**`pyproject.toml`**

```toml
--8<-- "examples/nested/pyproject.toml"
```

**`build_ext.py`** — the same script as the mixed example above. It compiles
every `.c` file it finds, however deep.

**Prefer `make`?** The same project, driven by a Makefile:

```sh
pip install ./examples/nested-make
```

**`Makefile`**

```makefile
--8<-- "examples/nested-make/Makefile"
```

______________________________________________________________________

## A Makefile with clang-cl (Windows)

You do not need this example to build on Windows: every other one works there.
It shows how to write your own Makefile for clang-cl.

An explicit Makefile build with clang-cl against native CPython (the MSVC
ABI). The key difference from Linux: `JUST_BUILDIT_LIBS` is non-empty on
Windows — it is the path to `python3X.lib` — and, being an input file, goes
**after** the sources. `JUST_BUILDIT_LDFLAGS` is `-LD`, MSVC's spelling of
"build a DLL", and `-o` names the output as elsewhere. On
Linux and macOS `JUST_BUILDIT_LIBS` is empty and the rule is a no-op either
way.

[Browse `examples/clang-cl/`](https://github.com/just-buildit/just-buildit/tree/main/examples/clang-cl)

**Requires:** what [Windows](#windows) needs, and GNU `make`
(`winget install ezwinports.make`).

**Try it:**

```sh
pip install ./examples/clang-cl
python -c "import add; print(add.add(1, 2))"
```

**`pyproject.toml`**

```toml
--8<-- "examples/clang-cl/pyproject.toml"
```

**`Makefile`**

```makefile
--8<-- "examples/clang-cl/Makefile"
```

**`src/add/add.c`** — same as the zero-config example above.

**Wheel repair on Windows**

For distribution, remove `repair = false`. just-buildit then runs `delvewheel`
through `uvx`, which bundles the required DLLs into the wheel.

______________________________________________________________________

## Bazel

A `build_ext.py` script bridges just-buildit and Bazel, forwarding
environment variables into the build via `--action_env`.

**Requires:** [Bazel](https://bazel.build/install), C compiler

[Browse `examples/bazel/`](https://github.com/just-buildit/just-buildit/tree/main/examples/bazel)

```sh
pip install ./examples/bazel
python -c "import greeter; print(greeter.greet('world'))"
```

**`pyproject.toml`**

```toml
--8<-- "examples/bazel/pyproject.toml"
```

**`build_ext.py`**

```python
--8<-- "examples/bazel/build_ext.py"
```

**`BUILD.bazel`**

```python
--8<-- "examples/bazel/BUILD.bazel"
```

**`src/greeter.c`**

```c
--8<-- "examples/bazel/src/greeter.c"
```

For pre-built `.so` files from a Bazel C++ rule (e.g. nanobind), the same
pattern applies: `build_ext.py` runs the Bazel target and copies the output
into `$JUST_BUILDIT_OUTPUT_DIR`, renaming with `$JUST_BUILDIT_EXT_SUFFIX`.

______________________________________________________________________

## Scaffolding with just-makeit

No build system yet? [just-makeit](https://github.com/just-buildit/just-makeit) generates a complete CMake-based C extension project that wires up just-buildit out of the box — no configuration needed.

**Requires:** `cmake` ≥ 3.16, C99 compiler, NumPy

```sh
pip install just-makeit
just-makeit new my_dsp --object gain --state gain:double:1.0
cd my_dsp
pip install .
```

The generated layout:

```
my_dsp/
  just-makeit.toml            # project config — single source of truth
  CMakeLists.txt
  Makefile
  pyproject.toml              # just-buildit backend, command = "make just-build"
  README.md
  Doxyfile                    # Doxygen config (pre-configured)
  zensical.toml               # docs scaffolding
  compile_commands.json       # clangd / IDE support
  cmake/
    my-dsp.pc.in              # pkg-config template
    my_dsp-config.cmake.in    # CMake find_package support
  docs/
    index.md
    api.md
  native/
    inc/
      clib_common.h           # shared C types
      pyex_common.h           # Python extension helpers
      my_dsp.h                # umbrella header
      gain/
        gain_core.h           # C API (state struct, create/destroy/step/reset)
    src/
      my_dsp_lib.c            # library version stub
      gain/
        gain_core.c           # algorithm  ← implement step() here
        gain_ext.c            # Python binding  ← do not edit
        CMakeLists.txt
    tests/
      test_gain_core.c        # CTest lifecycle test
    benchmarks/
      bench_gain_core.c       # C timing benchmark
      jm_bench.h              # header-only bench stats library
  benchmarks/
    history/                  # dated JSON snapshots (git-ignored locally)
  src/my_dsp/
    __init__.py
    gain.pyi                  # type stub (regenerated on every mutation)
    tests/
      __init__.py
      test_gain.py            # pytest suite
    benchmarks/
      __init__.py
      bench_gain.py           # Python throughput benchmark
```

The generated `pyproject.toml` uses just-buildit with no extra work:

```toml
[build-system]
requires = ["just-buildit", "numpy"]
build-backend = "just_buildit"

[tool.just-buildit]
command = "make just-build"
```

Add a new object at any time with `just-makeit object <name>`. Add state
variables to an existing object with `just-makeit add --state name:type[:default]`. just-buildit remains agnostic to how many objects
exist — it packages whatever `make just-build` writes to
`$JUST_BUILDIT_OUTPUT_DIR`.

Use `just-makeit apply` to materialise a project from a TOML manifest
alone — useful for CI templates and composing projects declaratively. See
the [just-makeit docs](https://just-buildit.github.io/just-makeit/) for
the full reference.
