// P2P 磁力引擎 JNI 垫片（2026-11-28 第一步）。
//
// 引擎本体是按需下载的 Go c-shared 库（libmagnet_engine.so，
// 落 App 私有目录），不能在编译期链接。本垫片随包编译成
// libmoyi_magnet_jni.so，只做一件事：dlopen 私有目录里的引擎
// .so，把 Kotlin 的 nativeStart/nativeStop/nativePing 转发到
// 引擎导出的 EngineStart/EngineStop/EnginePing。
//
// 为什么要垫片：Go 运行时不能与主进程已载的 Go 核同进程，
// 引擎跑在 :magnet 独立进程（见 MagnetEngineService）；Kotlin
// 调 C 导出符号必须过 JNI，这一层就是那座桥。用
// RegisterNatives 动态注册，避免静态命名与 Kotlin 侧声明
// 形态（object/companion）耦合。
#include <jni.h>
#include <dlfcn.h>
#include <android/log.h>
#include <string>

#define LOG_TAG "MagnetJni"
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

namespace {

typedef char* (*EngineStartFn)(const char*);
typedef void (*EngineStopFn)(void);
typedef char* (*EnginePingFn)(void);
typedef void (*EngineFreeFn)(char*);

void* g_handle = nullptr;
EngineStartFn g_start = nullptr;
EngineStopFn g_stop = nullptr;
EnginePingFn g_ping = nullptr;
EngineFreeFn g_free = nullptr;

bool EnsureLoaded(const char* path) {
  if (g_handle != nullptr) return true;
  g_handle = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
  if (g_handle == nullptr) {
    LOGE("dlopen magnet engine failed: %s", dlerror());
    return false;
  }
  g_start = reinterpret_cast<EngineStartFn>(dlsym(g_handle, "EngineStart"));
  g_stop = reinterpret_cast<EngineStopFn>(dlsym(g_handle, "EngineStop"));
  g_ping = reinterpret_cast<EnginePingFn>(dlsym(g_handle, "EnginePing"));
  g_free = reinterpret_cast<EngineFreeFn>(dlsym(g_handle, "EngineFree"));
  if (g_start == nullptr || g_stop == nullptr) {
    LOGE("magnet engine missing EngineStart/EngineStop exports");
    return false;
  }
  return true;
}

std::string ToStdString(JNIEnv* env, jstring value) {
  if (value == nullptr) return std::string();
  const char* chars = env->GetStringUTFChars(value, nullptr);
  if (chars == nullptr) return std::string();
  std::string out(chars);
  env->ReleaseStringUTFChars(value, chars);
  return out;
}

jstring NativeStart(JNIEnv* env, jobject thiz, jstring engine_path,
                    jstring config_json) {
  std::string path = ToStdString(env, engine_path);
  std::string config = ToStdString(env, config_json);
  if (!EnsureLoaded(path.c_str())) return nullptr;
  char* result = g_start(config.c_str());
  if (result == nullptr) return nullptr;
  jstring out = env->NewStringUTF(result);
  if (g_free != nullptr) g_free(result);
  return out;
}

void NativeStop(JNIEnv* env, jobject thiz, jstring engine_path) {
  std::string path = ToStdString(env, engine_path);
  if (g_handle == nullptr && !path.empty()) {
    EnsureLoaded(path.c_str());
  }
  if (g_stop != nullptr) g_stop();
}

jstring NativePing(JNIEnv* env, jobject thiz, jstring engine_path) {
  std::string path = ToStdString(env, engine_path);
  if (!EnsureLoaded(path.c_str()) || g_ping == nullptr) return nullptr;
  char* result = g_ping();
  if (result == nullptr) return nullptr;
  jstring out = env->NewStringUTF(result);
  if (g_free != nullptr) g_free(result);
  return out;
}

const JNINativeMethod kMethods[] = {
    {"nativeStart", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;",
     reinterpret_cast<void*>(NativeStart)},
    {"nativeStop", "(Ljava/lang/String;)V",
     reinterpret_cast<void*>(NativeStop)},
    {"nativePing", "(Ljava/lang/String;)Ljava/lang/String;",
     reinterpret_cast<void*>(NativePing)},
};

}  // namespace

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void* reserved) {
  JNIEnv* env = nullptr;
  if (vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) != JNI_OK) {
    return JNI_ERR;
  }
  jclass clazz = env->FindClass("moyi/MagnetEngineNative");
  if (clazz == nullptr) {
    LOGE("moyi/MagnetEngineNative class not found");
    return JNI_ERR;
  }
  if (env->RegisterNatives(clazz, kMethods,
                           sizeof(kMethods) / sizeof(kMethods[0])) != 0) {
    LOGE("RegisterNatives for MagnetEngineNative failed");
    return JNI_ERR;
  }
  return JNI_VERSION_1_6;
}
