cmake_minimum_required(VERSION 3.18)
project(moyi_quickjs)
add_library(moyi_quickjs SHARED
    quickjs/quickjs.c
    quickjs/libregexp.c
    quickjs/libunicode.c
    quickjs/cutils.c
    quickjs/libbf.c
    quickjs/moyi_quickjs.c
    quickjs/quickjs_jni.c)
target_compile_definitions(moyi_quickjs PRIVATE CONFIG_VERSION="2024-01-13" CONFIG_BIGNUM)
target_include_directories(moyi_quickjs PRIVATE quickjs)
find_library(log-lib log)
target_link_libraries(moyi_quickjs ${log-lib} m)

# P2P 磁力引擎 JNI 垫片：dlopen 私有目录里按需下载的引擎 .so，
# 转发 EngineStart/EngineStop/EnginePing（见 magnet_jni.cpp）。
add_library(moyi_magnet_jni SHARED magnet_jni.cpp)
target_link_libraries(moyi_magnet_jni ${log-lib} dl)
