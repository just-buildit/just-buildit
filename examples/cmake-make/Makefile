# The same build as examples/cmake, driven by make.
export CC := $(JUST_BUILDIT_CC)

# Start clean: an old _build remembers tools from a finished pip install.
pyext: clean
	cmake -S . -B _build -G Ninja -DCMAKE_BUILD_TYPE=Release
	cmake --build _build
	cmake --install _build --prefix "$(JUST_BUILDIT_OUTPUT_DIR)"

clean:
	cmake -E rm -rf _build

.PHONY: pyext clean
