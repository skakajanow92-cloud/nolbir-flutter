# CMake generated Testfile for 
# Source directory: /home/vboxuser/Desktop/nolbir-flutter/litedb
# Build directory: /home/vboxuser/Desktop/nolbir-flutter/litedb/build
# 
# This file includes the relevant testing commands required for 
# testing this directory and lists subdirectories to be tested as well.
add_test(safe_engine "/home/vboxuser/Desktop/nolbir-flutter/litedb/build/safe_engine_test")
set_tests_properties(safe_engine PROPERTIES  _BACKTRACE_TRIPLES "/home/vboxuser/Desktop/nolbir-flutter/litedb/CMakeLists.txt;81;add_test;/home/vboxuser/Desktop/nolbir-flutter/litedb/CMakeLists.txt;0;")
add_test(e2e "/home/vboxuser/Desktop/nolbir-flutter/litedb/tests/e2e.sh" "/home/vboxuser/Desktop/nolbir-flutter/litedb/build/litedbd" "/home/vboxuser/Desktop/nolbir-flutter/litedb/build/litedb-cli")
set_tests_properties(e2e PROPERTIES  _BACKTRACE_TRIPLES "/home/vboxuser/Desktop/nolbir-flutter/litedb/CMakeLists.txt;82;add_test;/home/vboxuser/Desktop/nolbir-flutter/litedb/CMakeLists.txt;0;")
