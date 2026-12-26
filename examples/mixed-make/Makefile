# The same build as examples/mixed, driven by make.
OUT := $(JUST_BUILDIT_OUTPUT_DIR)/calc
EXT := $(OUT)/_core$(JUST_BUILDIT_EXT_SUFFIX)

all: $(EXT)

# Copied with Python, so this needs nothing but make: Windows has no cp.
$(EXT): src/calc/_core.c src/calc/__init__.py
	"$(JUST_BUILDIT_PYTHON)" -c "import shutil as s; s.copytree('src/calc', '$(OUT)', ignore=s.ignore_patterns('*.c'), dirs_exist_ok=True)"
	$(JUST_BUILDIT_CC) $(JUST_BUILDIT_LDFLAGS) \
		-I"$(JUST_BUILDIT_INCLUDE_DIR)" \
		src/calc/_core.c \
		-o $(EXT) \
		$(JUST_BUILDIT_LIBS)

clean:
	rm -f src/calc/_core*.so src/calc/_core*.pyd
