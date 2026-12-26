# The same build as build_ext.py, for those who prefer make. To use it, set
# `command = "make"` in pyproject.toml.
OUT := $(JUST_BUILDIT_OUTPUT_DIR)
EXT := $(JUST_BUILDIT_EXT_SUFFIX)
CC_EXT = $(JUST_BUILDIT_CC) $(JUST_BUILDIT_LDFLAGS) -I"$(JUST_BUILDIT_INCLUDE_DIR)" $< -o $@ $(JUST_BUILDIT_LIBS)

EXTS := \
	$(OUT)/imagelib/filters/_blur$(EXT) \
	$(OUT)/imagelib/codec/_encode$(EXT)

PY := $(wildcard src/imagelib/*.py src/imagelib/*/*.py)

all: $(EXTS) $(PY:src/%=$(OUT)/%)

$(OUT)/%.py: src/%.py
	mkdir -p $(@D)
	cp $< $@

$(OUT)/imagelib/filters/_blur$(EXT): src/imagelib/filters/_blur.c | $(OUT)/imagelib/filters
	$(CC_EXT)

$(OUT)/imagelib/codec/_encode$(EXT): src/imagelib/codec/_encode.c | $(OUT)/imagelib/codec
	$(CC_EXT)

$(OUT)/imagelib/filters $(OUT)/imagelib/codec:
	mkdir -p $@

clean:
	rm -f src/imagelib/filters/_blur*.so src/imagelib/filters/_blur*.pyd
	rm -f src/imagelib/codec/_encode*.so src/imagelib/codec/_encode*.pyd
