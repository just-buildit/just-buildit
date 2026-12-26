# The same build as examples/meson, driven by make.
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
