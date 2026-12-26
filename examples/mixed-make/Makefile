# The same build as examples/mixed, driven by make. Paths are in quotes, for a
# folder with a space such as C:/Users/Jane Doe.
EXT = $(JUST_BUILDIT_OUTPUT_DIR)/calc/_core$(JUST_BUILDIT_EXT_SUFFIX)

build: src/calc/_core.c python
	$(JUST_BUILDIT_CC) $(JUST_BUILDIT_LDFLAGS) \
		-I"$(JUST_BUILDIT_INCLUDE_DIR)" \
		$< \
		-o "$(EXT)" \
		$(JUST_BUILDIT_LIBS)

# Copied with Python, so this needs nothing but make: Windows has no cp.
python:
	"$(JUST_BUILDIT_PYTHON)" -c "import os, shutil as s; s.copytree('src/calc', os.environ['JUST_BUILDIT_OUTPUT_DIR'] + '/calc', ignore=s.ignore_patterns('*.c'), dirs_exist_ok=True)"

clean:
	rm -f src/calc/_core*.so src/calc/_core*.pyd

.PHONY: build python clean
