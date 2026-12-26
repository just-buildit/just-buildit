# just-buildit runs `make` and fills in every JUST_BUILDIT_* name. The same
# line builds with cc on Linux and macOS and with clang-cl on Windows.
TARGET := $(JUST_BUILDIT_OUTPUT_DIR)/$(JUST_BUILDIT_NAME)$(JUST_BUILDIT_EXT_SUFFIX)

$(TARGET): src/add/add.c
	$(JUST_BUILDIT_CC) $(JUST_BUILDIT_LDFLAGS) -O2 \
		-I"$(JUST_BUILDIT_INCLUDE_DIR)" $< -o $@ $(JUST_BUILDIT_LIBS)
