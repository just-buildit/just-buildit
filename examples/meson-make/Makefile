# The same build as examples/meson, driven by make.
export CC := $(JUST_BUILDIT_CC)
PYTHON := $(or $(JUST_BUILDIT_PYTHON),python3)

# Copied with Python, so this needs only make and Meson: Windows has no cp.
# Start clean: an old _build remembers tools from a finished pip install.
pyext: clean
	meson setup _build -Dbuildtype=release \
	    -Dpython_path="$(PYTHON)"
	meson compile -C _build
	"$(PYTHON)" -c "import glob, os, shutil; shutil.copy(glob.glob('_build/*$(JUST_BUILDIT_EXT_SUFFIX)')[0], os.environ['JUST_BUILDIT_OUTPUT_DIR'])"

clean:
	"$(PYTHON)" -c "import shutil; shutil.rmtree('_build', ignore_errors=True)"

.PHONY: pyext clean
