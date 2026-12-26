# The same build as examples/nested, driven by make. Paths are in quotes, for a
# folder with a space such as C:/Users/Jane Doe.
OUT = $(JUST_BUILDIT_OUTPUT_DIR)/imagelib
EXT = $(JUST_BUILDIT_EXT_SUFFIX)
CC_EXT = $(JUST_BUILDIT_CC) $(JUST_BUILDIT_LDFLAGS) -I"$(JUST_BUILDIT_INCLUDE_DIR)"

all: blur encode

blur: src/imagelib/filters/_blur.c python
	$(CC_EXT) $< -o "$(OUT)/filters/_blur$(EXT)" $(JUST_BUILDIT_LIBS)

encode: src/imagelib/codec/_encode.c python
	$(CC_EXT) $< -o "$(OUT)/codec/_encode$(EXT)" $(JUST_BUILDIT_LIBS)

# Copied with Python, so this needs nothing but make: Windows has no cp.
python:
	"$(JUST_BUILDIT_PYTHON)" -c "import os, shutil as s; s.copytree('src/imagelib', os.environ['JUST_BUILDIT_OUTPUT_DIR'] + '/imagelib', ignore=s.ignore_patterns('*.c'), dirs_exist_ok=True)"

clean:
	rm -f src/imagelib/filters/_blur*.so src/imagelib/filters/_blur*.pyd
	rm -f src/imagelib/codec/_encode*.so src/imagelib/codec/_encode*.pyd

.PHONY: all blur encode python clean
