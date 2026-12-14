# SPDX-License-Identifier: MIT
cmake_minimum_required(VERSION 3.16)
project(elp_telemetryd VERSION 1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()
add_compile_options(-Wall -Wextra -Wshadow -Wconversion -Wno-sign-conversion)

option(ELP_BUILD_TESTS "Build host unit tests" ON)

add_library(elpcore STATIC src/packet.cpp src/iio.cpp src/util.cpp)
target_include_directories(elpcore PUBLIC include)

add_executable(telemetryd src/telemetryd.cpp)
target_link_libraries(telemetryd PRIVATE elpcore)
add_executable(telemetry-probe src/telemetry_probe.cpp)
target_link_libraries(telemetry-probe PRIVATE elpcore)
add_executable(iio-latency src/iio_latency.cpp)
target_link_libraries(iio-latency PRIVATE elpcore)

install(TARGETS telemetryd telemetry-probe iio-latency RUNTIME DESTINATION bin)

if(ELP_BUILD_TESTS)
  enable_testing()
  add_executable(elp_unit_tests tests/unit_tests.cpp)
  target_link_libraries(elp_unit_tests PRIVATE elpcore)
  add_test(NAME unit COMMAND elp_unit_tests)
  add_test(NAME selftest COMMAND telemetryd --selftest)
endif()
