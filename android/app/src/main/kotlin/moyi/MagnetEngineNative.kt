package moyi

/**
 * P2P 磁力引擎的原生入口声明（2026-11-28 第一步）。
 *
 * 实现不在本类里：libmoyi_magnet_jni.so（cpp/magnet_jni.cpp）
 * 在 JNI_OnLoad 里用 RegisterNatives 把这三个方法绑到垫片，
 * 垫片再 dlopen 私有目录里按需下载的 libmagnet_engine.so
 * （Go c-shared，anacrolix/torrent），转发到它的
 * EngineStart/EngineStop/EnginePing 导出。
 *
 * 本类只在 :magnet 进程里被 MagnetEngineService 加载使用；
 * 主进程绝不碰它（主进程已载 Go 核，两个 Go 运行时同进程
 * 是硬伤，见设计第二节）。
 */
object MagnetEngineNative {
    init {
        System.loadLibrary("moyi_magnet_jni")
    }

    /** 启动引擎：入参是引擎 .so 绝对路径与配置 JSON，
     *  返回引擎回的 JSON（{"ok":true,"port":…,"token":…}），
     *  失败返回 null。 */
    external fun nativeStart(enginePath: String, configJson: String): String?

    /** 停引擎（停任务、关回环服务、关 BT 客户端）。 */
    external fun nativeStop(enginePath: String)

    /** 存活探针：正常返回 "pong"。 */
    external fun nativePing(enginePath: String): String?
}
