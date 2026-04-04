cmake_minimum_required(VERSION 3.16)
project(telemetry_scrubber LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

include(FetchContent)
set(FETCHCONTENT_UPDATES_DISCONNECTED ON)

FetchContent_Declare(
  cpp-httplib
  GIT_REPOSITORY https://github.com/yhirose/cpp-httplib.git
  GIT_TAG v0.14.3
)
FetchContent_Declare(
  nlohmann_json
  GIT_REPOSITORY https://github.com/nlohmann/json.git
  GIT_TAG v3.11.3
)

FetchContent_MakeAvailable(cpp-httplib nlohmann_json)

add_executable(proxy
  src/main.cpp
  src/privacy_engine.cpp
  src/log_store.cpp
)

target_include_directories(proxy PRIVATE src)

target_link_libraries(proxy PRIVATE httplib::httplib nlohmann_json::nlohmann_json)

if(MSVC)
  target_compile_options(proxy PRIVATE /W4 /permissive-)
else()
  target_compile_options(proxy PRIVATE -Wall -Wextra -Wpedantic)
endif()
