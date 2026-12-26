# The same build as build_ext.py, for those who prefer make. To use it, set
# `command = "make pyext"` in pyproject.toml.
export CC := $(JUST_BUILDIT_CC)

# Start clean: an old _build remembers tools from a finished pip install.
pyext: clean
	meson setup _build -Dbuildtype=release \
	    -Dpython_path="$${JUST_BUILDIT_PYTHON:-python3}"
	meson compile -C _build
	cp _build/*$(JUST_BUILDIT_EXT_SUFFIX) $(JUST_BUILDIT_OUTPUT_DIR)/

clean:
	rm -rf _build

.PHONY: pyext clean
