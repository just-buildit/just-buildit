# The same build as build.cmake, for those who prefer make. To use it, set
# `command = "make pyext"` in pyproject.toml.
export CC := $(JUST_BUILDIT_CC)

# Start clean: an old _build remembers tools from a finished pip install.
pyext: clean
	cmake -S . -B _build -G Ninja -DCMAKE_BUILD_TYPE=Release
	cmake --build _build
	cmake --install _build --prefix $(JUST_BUILDIT_OUTPUT_DIR)

clean:
	cmake -E rm -rf _build

.PHONY: pyext clean
