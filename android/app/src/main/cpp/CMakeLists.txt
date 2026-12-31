cmake_minimum_required(VERSION 3.22.1)
project(tinyasr_jni C)

set(TINYASR_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../third_party/tinyasr")
set(TINYASR_LIB "${TINYASR_DIR}/${ANDROID_ABI}/libtinyasr.a")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${TINYASR_LIB}")

add_library(tinyasr_jni SHARED tinyasr_jni.c)
target_link_libraries(tinyasr_jni log)

if(EXISTS "${TINYASR_LIB}")
    message(STATUS "Linking native libtinyasr.a for ${ANDROID_ABI}")
    target_compile_definitions(tinyasr_jni PRIVATE HAS_TINYASR=1)
    target_include_directories(tinyasr_jni PRIVATE "${TINYASR_DIR}/include")
    target_link_libraries(tinyasr_jni "${TINYASR_LIB}" m)
else()
    message(WARNING "libtinyasr.a not found for ${ANDROID_ABI}. Run scripts/prepare-android-tinyasr.sh to enable native inference.")
endif()
