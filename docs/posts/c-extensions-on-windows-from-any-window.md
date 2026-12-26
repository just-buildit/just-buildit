# C extensions on Windows, from any window

`pip install .` on a C extension has always been harder on Windows. You had to
open the right kind of window, for the right architecture, and most examples
assumed `make` and a Unix shell. just-buildit 0.9 removes those steps.

______________________________________________________________________

## Any window works

Building C on Windows used to start with finding the "Developer PowerShell".
In any other window, the build ended with this:

```
The system cannot find the file specified
```

just-buildit now finds Visual Studio and sets up its compiler, clang-cl, by
itself. PowerShell, Command Prompt or an editor's terminal all work:

```powershell
pip install uv
pip install .
```

uv is needed once. It runs the tool that makes your wheel work on other
machines. If uv or the compiler is missing, the error says how to install it.

______________________________________________________________________

## Windows on ARM works too

An ARM64 Python cannot load an x64 extension. That mistake used to be quiet:
the build passed, and the import failed.

just-buildit now builds for the Python you are using, x64 or ARM64. If a window
is already set up for the wrong one, it stops before the build and says so.

______________________________________________________________________

## One setup for all, or the best for yours

The simplest setup that works everywhere is no build command at all. Put your C
files in `src/<name>/`, and just-buildit compiles them on Linux, macOS and
Windows. If you need steps of your own, use a Python script:

```toml
[tool.just-buildit]
command = "python build_ext.py"
```

`python` here is the Python that is building, so there is nothing more to
install. The [`mixed` example](../examples.md#mixed-pure-python-c-extension) has
such a script.

On Linux and macOS, `make` comes with the compiler, and a Makefile may suit you
better. Your command now gets `JUST_BUILDIT_CC`, the compiler to use: `cc`
there, `clang-cl` on Windows, or your own `$CC`. This is a whole Makefile:

```makefile
--8<-- "examples/makefile/Makefile"
```

It builds on Windows too, after `winget install ezwinports.make`.

______________________________________________________________________

## Examples you can run anywhere

The same commands work on Linux, macOS and Windows, with a
[C compiler](../examples.md#get-a-c-compiler):

```sh
git clone https://github.com/just-buildit/just-buildit
cd just-buildit
pip install ./examples/make
python -c "import add; print(add.add(1, 2))"
```

`cmake`, `meson`, `mixed` and `nested` no longer need `make`. If you prefer it,
install `cmake-make`, `meson-make`, `mixed-make` or `nested-make`: the same
projects, driven by a Makefile. If you use Bazel, that example now builds on
Windows as well.

They are built on every change, on x64 and ARM64 Windows, in a window
where nothing was set up first. See the [examples](../examples.md).

______________________________________________________________________

## The same wheel tomorrow

Before a wheel is shipped, a repair tool sets its platform tag and copies in the
libraries it needs. just-buildit used to run the newest version of that tool, so
your wheel could change without a change to your project.

Each just-buildit release now names exact versions. To choose another, set
`repair` in your
[configuration](../configuration.md#wheel-repair).

______________________________________________________________________

## Get it

New builds pick up the latest just-buildit on their own, unless your project
pins it. To require these features:

```toml
[build-system]
requires = ["just-buildit>=0.9.1"]
build-backend = "just_buildit"
```

New to just-buildit? Start with
[why it exists](python-c-extensions-shouldnt-be-this-hard.md), or
[get a C compiler](../examples.md#get-a-c-compiler) and build an example.
