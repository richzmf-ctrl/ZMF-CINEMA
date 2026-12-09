cmake_minimum_required(VERSION 3.16)
project(WorldFamilyTreeRTV VERSION 0.1.0 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

option(ZMF_BUILD_TESTS "Build automated tests" ON)

if(MSVC)
  add_compile_options(/W3 /utf-8)
else()
  add_compile_options(-Wall -Wno-unused-parameter -Wno-sign-compare -Wno-missing-field-initializers)
  set(CMAKE_CXX_FLAGS_RELEASE "-O2")
endif()

# ---------------------------------------------------------------- SQLite (public domain)
add_library(zmf_sqlite STATIC third_party/sqlite/sqlite3.c)
target_include_directories(zmf_sqlite PUBLIC third_party/sqlite)
target_compile_definitions(zmf_sqlite PRIVATE SQLITE_THREADSAFE=1 SQLITE_OMIT_LOAD_EXTENSION SQLITE_DEFAULT_WAL_SYNCHRONOUS=1)
if(NOT MSVC)
  target_compile_options(zmf_sqlite PRIVATE -w)
endif()

# ---------------------------------------------------------------- ZMF Reality Engine
file(GLOB_RECURSE ZMF_ENGINE_SRC CONFIGURE_DEPENDS engine/*.cpp)
list(FILTER ZMF_ENGINE_SRC EXCLUDE REGEX ".*/win32/.*")
add_library(zmf_engine STATIC ${ZMF_ENGINE_SRC})
target_include_directories(zmf_engine PUBLIC engine .)
target_link_libraries(zmf_engine PUBLIC zmf_sqlite)
if(WIN32)
  target_link_libraries(zmf_engine PUBLIC ws2_32 psapi iphlpapi winmm ole32 oleaut32 uuid)
  target_compile_definitions(zmf_engine PUBLIC NOMINMAX WIN32_LEAN_AND_MEAN _WIN32_WINNT=0x0A00)
else()
  find_package(Threads REQUIRED)
  target_link_libraries(zmf_engine PUBLIC Threads::Threads)
endif()

# ---------------------------------------------------------------- WorldFamilyTree RTV game/network layer
file(GLOB_RECURSE ZMF_GAME_SRC CONFIGURE_DEPENDS game/*.cpp)
add_library(zmf_game STATIC ${ZMF_GAME_SRC})
target_link_libraries(zmf_game PUBLIC zmf_engine)
target_include_directories(zmf_game PUBLIC game)

# ---------------------------------------------------------------- Applications
# Headless network server: runs the simulation, cameras, streaming and episode production.
add_executable(zmf_rtv_server app/main_server.cpp app/Runtime.cpp)
target_link_libraries(zmf_rtv_server PRIVATE zmf_game)

if(WIN32)
  file(GLOB ZMF_WIN_SRC CONFIGURE_DEPENDS engine/win32/*.cpp)
  add_executable(WorldFamilyTreeRTV WIN32 app/main_win.cpp app/Runtime.cpp app/ProducerUI.cpp ${ZMF_WIN_SRC} app/resources.rc)
  target_link_libraries(WorldFamilyTreeRTV PRIVATE zmf_game d3d11 dxgi d3dcompiler user32 gdi32 sapi)
  if(NOT MSVC)
    target_link_options(WorldFamilyTreeRTV PRIVATE -static -static-libgcc -static-libstdc++)
    target_link_options(zmf_rtv_server PRIVATE -static -static-libgcc -static-libstdc++)
  endif()
endif()

if(ZMF_BUILD_TESTS)
  enable_testing()
  add_executable(zmf_tests tests/test_main.cpp)
  target_link_libraries(zmf_tests PRIVATE zmf_game)
  add_test(NAME zmf_tests COMMAND zmf_tests ${CMAKE_SOURCE_DIR})
endif()
