# A macOS command-line host for the engine exactly as the app compiles it.
#
# Engine/woof/src/CMakeLists.txt has two shapes: `if(IOS)` builds the static
# library the app links (woof_ios.c for i_main.c, WOOF_IOS defined), and the
# other builds upstream's `woof` executable. Scripts/demo-differential.sh
# needs the first shape -- the patch set lives almost entirely behind
# WOOF_IOS -- on a machine that can run it without a simulator. Setting IOS
# here, in a project whose platform is still macOS, selects that shape and
# changes nothing else: no other CMake file under Engine/woof reads IOS.
#
# Nothing here is part of the app. Scripts/demo-differential.sh is the only
# caller.
cmake_minimum_required(VERSION 3.21)
project(waddle-demo-host C)

if(NOT WOOF_SOURCE_DIR)
    message(FATAL_ERROR "pass -DWOOF_SOURCE_DIR=<path to Engine/woof>")
endif()
if(NOT APPLE)
    # woof_ios.c includes <mach-o/dyld.h>.
    message(FATAL_ERROR "the iOS-shaped engine builds only on an Apple host")
endif()

set(IOS TRUE)
add_subdirectory("${WOOF_SOURCE_DIR}" woof)

get_target_property(woof_definitions woof INTERFACE_COMPILE_DEFINITIONS)
if(NOT "WOOF_IOS" IN_LIST woof_definitions)
    message(FATAL_ERROR
        "the engine target does not define WOOF_IOS: setting IOS no longer "
        "selects the app's shape of Engine/woof/src/CMakeLists.txt")
endif()

add_executable(woof-host host_main.c)
target_include_directories(woof-host PRIVATE "${WOOF_SOURCE_DIR}/src")
target_link_libraries(woof-host PRIVATE woof)
# Beside woof.pk3, which the engine finds through SDL_GetBasePath().
set_target_properties(woof-host PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/woof/src")
