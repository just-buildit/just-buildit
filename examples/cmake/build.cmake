# Configure, build and install, on Linux, macOS and Windows alike. Run by
# `cmake -P build.cmake`, so the build needs no make and no shell.

# Start clean: an old _build remembers tools from a finished pip install.
file(REMOVE_RECURSE _build)

set(ENV{CC} "$ENV{JUST_BUILDIT_CC}")

function(run)
    execute_process(COMMAND ${CMAKE_COMMAND} ${ARGN} RESULT_VARIABLE failed)
    if(failed)
        message(FATAL_ERROR "cmake ${ARGN} failed")
    endif()
endfunction()

run(-S . -B _build -G Ninja -DCMAKE_BUILD_TYPE=Release)
run(--build _build)
run(--install _build --prefix "$ENV{JUST_BUILDIT_OUTPUT_DIR}")
