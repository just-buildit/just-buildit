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

# clang-cl takes MSVC's flags: -LD builds a DLL (JUST_BUILDIT_LDFLAGS), -Fe:
# names the output and -Fo the object's folder. Write them with "-": Git's sh
# would read "/LD" as a path. JUST_BUILDIT_LIBS is the path to python3X.lib,
# an ordinary input file, so it goes after the sources. just-buildit removes
# the .obj, .lib and .exp files from the output before packaging.
$(TARGET):
	$(CC) $(JUST_BUILDIT_LDFLAGS) \
		-I"$(JUST_BUILDIT_INCLUDE_DIR)" \
		src/add/add.c \
		-Fo$(JUST_BUILDIT_OUTPUT_DIR)/ \
		-Fe:$(TARGET) \
		$(JUST_BUILDIT_LIBS)

clean:
	rm -f src/add/add*.pyd
