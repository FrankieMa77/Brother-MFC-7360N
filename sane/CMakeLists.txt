cmake_minimum_required(VERSION 3.20)
project(mfc_sane C CXX)

set(SANE_SRC "${CMAKE_CURRENT_SOURCE_DIR}/../third_party/sane-backends" CACHE PATH "sane-backends source tree")
set(DEPS_PREFIX "${CMAKE_CURRENT_SOURCE_DIR}/../build/deps" CACHE PATH "static dependency prefix")
set(SANE_CONFIG_DIR "/nonexistent/sane.d" CACHE STRING "compiled-in sane.d directory")
set(SANE_DATA_DIR "/nonexistent/sane" CACHE STRING "compiled-in sane data directory")
option(SANE_REPLAY "build the test-only helper with sanei_usb record and replay" OFF)
set(SANE_VERSION "1.4.0-brother_mfp")
set(SANE_V_MAJOR 1)
set(SANE_V_MINOR 4)

foreach(var CMAKE_C_FLAGS_RELEASE CMAKE_CXX_FLAGS_RELEASE)
  string(REGEX REPLACE "(^| )[/-]D *NDEBUG($| )" " " "${var}" "${${var}}")
endforeach()

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(THREADS_PREFER_PTHREAD_FLAG ON)
find_package(Threads REQUIRED)

set(GEN "${CMAKE_CURRENT_BINARY_DIR}/gen")
configure_file("${CMAKE_CURRENT_SOURCE_DIR}/config.h.in" "${GEN}/include/sane/config.h" @ONLY)
file(WRITE "${GEN}/include/_stdint.h" "#include <stdint.h>\n")
file(MAKE_DIRECTORY "${GEN}/anchor")

set(SANE_INCLUDES
  "${GEN}/anchor"
  "${GEN}/include"
  "${SANE_SRC}/include"
  "${DEPS_PREFIX}/include"
  "${DEPS_PREFIX}/include/libusb-1.0")

set(BACKEND_DIR "${SANE_SRC}/backend/brother_mfp")
set(BACKEND_SOURCES
  "${BACKEND_DIR}/brother_mfp-common.cpp"
  "${BACKEND_DIR}/brother_mfp-driver_usb.cpp"
  "${BACKEND_DIR}/brother_mfp-family.cpp"
  "${BACKEND_DIR}/brother_mfp-family5.cpp"
  "${BACKEND_DIR}/brother_mfp-family234.cpp"
  "${BACKEND_DIR}/brother_mfp-data-decoder.cpp"
  "${BACKEND_DIR}/brother_mfp.cpp")

configure_file("${SANE_SRC}/backend/stubs.c" "${GEN}/brother_mfp-s.cpp" COPYONLY)

add_library(sane STATIC
  ${BACKEND_SOURCES}
  "${GEN}/brother_mfp-s.cpp"
  "${SANE_SRC}/backend/sane_strstatus.c"
  "${SANE_SRC}/sanei/sanei_init_debug.c"
  "${SANE_SRC}/sanei/sanei_constrain_value.c"
  "${SANE_SRC}/sanei/sanei_usb.c"
  "${SANE_SRC}/sanei/sanei_config.c")
target_include_directories(sane PRIVATE ${SANE_INCLUDES} "${SANE_SRC}/backend")
target_compile_definitions(sane PRIVATE BACKEND_NAME=brother_mfp LIBDIR="${SANE_DATA_DIR}")
target_compile_options(sane PRIVATE -Wno-deprecated-declarations -Wno-unused-parameter)
target_link_libraries(sane PUBLIC
  "${DEPS_PREFIX}/lib/libusb-1.0.a"
  "${DEPS_PREFIX}/lib/libjpeg.a"
  Threads::Threads
  "-framework IOKit"
  "-framework CoreFoundation"
  "-framework Security")

set(HELPER_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../native/scan-helper")
if(SANE_REPLAY)
  set(HELPER_NAME mfc7360n-scan-replay)
  target_compile_definitions(sane PRIVATE WITH_USB_RECORD_REPLAY=1)
  target_include_directories(sane PRIVATE "${CMAKE_OSX_SYSROOT}/usr/include/libxml2")
  target_link_libraries(sane PUBLIC xml2)
else()
  set(HELPER_NAME mfc7360n-scan)
endif()

add_executable(${HELPER_NAME}
  "${HELPER_DIR}/main.cpp"
  "${HELPER_DIR}/protocol.cpp")
target_include_directories(${HELPER_NAME} PRIVATE ${SANE_INCLUDES} "${HELPER_DIR}")
target_compile_options(${HELPER_NAME} PRIVATE -Wall -Wextra -Werror)
if(SANE_REPLAY)
  target_compile_definitions(${HELPER_NAME} PRIVATE MFC_USB_TRACE=1)
endif()
target_link_libraries(${HELPER_NAME} PRIVATE sane)

install(TARGETS ${HELPER_NAME} RUNTIME DESTINATION bin)
