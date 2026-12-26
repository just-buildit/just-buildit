# just-buildit runs `make` and fills in every JUST_BUILDIT_* name. The same
# line builds with cc on Linux and macOS and with clang-cl on Windows. Paths are
# in quotes, for a folder with a space such as C:/Users/Jane Doe.
OUT = $(JUST_BUILDIT_OUTPUT_DIR)/$(JUST_BUILDIT_NAME)$(JUST_BUILDIT_EXT_SUFFIX)

build: src/add/add.c
	$(JUST_BUILDIT_CC) $(JUST_BUILDIT_LDFLAGS) -O2 \
		-I"$(JUST_BUILDIT_INCLUDE_DIR)" $< -o "$(OUT)" $(JUST_BUILDIT_LIBS)

.PHONY: build
