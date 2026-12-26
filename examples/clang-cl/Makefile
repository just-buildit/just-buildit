# Windows: clang-cl against native CPython (the MSVC ABI). just-buildit loads
# Visual Studio's environment before it runs make.
#
# make's built-in CC is `cc`, which is not on a Windows PATH; an environment
# CC still wins, so only the built-in default is replaced.
ifeq ($(origin CC),default)
CC := clang-cl
endif

TARGET := $(JUST_BUILDIT_OUTPUT_DIR)/add$(JUST_BUILDIT_EXT_SUFFIX)

all: $(TARGET)

# clang-cl takes MSVC's flags, and -o. -LD builds a DLL (JUST_BUILDIT_LDFLAGS)
# and -O2 optimizes. Write flags with "-": Git's sh would read "/LD" as a path,
# and rewrites -Fe: and -Fo when a full path follows. JUST_BUILDIT_LIBS is the
# path to python3X.lib, an ordinary input file, so it goes after the sources.
# just-buildit removes the .lib and .exp files that -LD adds to the output.
$(TARGET):
	$(CC) $(JUST_BUILDIT_LDFLAGS) -O2 \
		-I"$(JUST_BUILDIT_INCLUDE_DIR)" \
		src/add/add.c \
		-o $(TARGET) \
		$(JUST_BUILDIT_LIBS)

clean:
	rm -f src/add/add*.pyd
