# The same build as examples/nested, driven by make.
OUT := $(JUST_BUILDIT_OUTPUT_DIR)/imagelib
EXT := $(JUST_BUILDIT_EXT_SUFFIX)
CC_EXT = $(JUST_BUILDIT_CC) $(JUST_BUILDIT_LDFLAGS) -I"$(JUST_BUILDIT_INCLUDE_DIR)" $< -o $@ $(JUST_BUILDIT_LIBS)

EXTS := \
	$(OUT)/filters/_blur$(EXT) \
	$(OUT)/codec/_encode$(EXT)

all: $(EXTS)

$(OUT)/filters/_blur$(EXT): src/imagelib/filters/_blur.c | $(OUT)
	$(CC_EXT)

$(OUT)/codec/_encode$(EXT): src/imagelib/codec/_encode.c | $(OUT)
	$(CC_EXT)

# Copied with Python, so this needs nothing but make: Windows has no cp.
$(OUT):
	"$(JUST_BUILDIT_PYTHON)" -c "import shutil as s; s.copytree('src/imagelib', '$(OUT)', ignore=s.ignore_patterns('*.c'), dirs_exist_ok=True)"

clean:
	rm -f src/imagelib/filters/_blur*.so src/imagelib/filters/_blur*.pyd
	rm -f src/imagelib/codec/_encode*.so src/imagelib/codec/_encode*.pyd
