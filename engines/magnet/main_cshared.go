//go:build !moyiengineexe

package main

// c-shared 形态的占位 main：真正的入口是 engine.go 里的
// EngineStart/EngineStop 导出函数，由 :magnet 进程的 Kotlin
// 服务经 JNI 垫片调用。桌面联调形态见 main_exe.go。
func main() {}
