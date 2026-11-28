# P2P 磁力引擎（engines/magnet）

魔蚁磁力 P2P 直连引擎的 Go 源码（2026-11-28 第一步落树）。
设计见 ~/workspace/moyi_magnet_p2p_20261127/DESIGN.md，
尖刺结论与兜底口径见同目录 SPIKE.md。

## 形态

- 引擎以 `-buildmode=c-shared` 编成 `libmagnet_engine.so`
  （arm64），不进安装包：打成「引擎包」zip 由市场按需下载，
  落 App 私有目录 `engines/magnet/<版本>/`，验 sha256 后才用。
- 运行时由 :magnet 独立进程的 Kotlin 服务
  （android/.../MagnetEngineService.kt）经 JNI 垫片
  （cpp/magnet_jni.cpp）调用导出函数 EngineStart/EngineStop，
  引擎在进程内起只绑 127.0.0.1 的回环 HTTP 服务。
  **不可改回主进程直载**：主进程已载 Go 核，两个 Go 运行时
  同进程是硬伤（设计第二节）。
- 主进程（壳）与播放器只经回环 HTTP 与引擎说话，接口见
  engine.go 文件头注释（/health、/add、/status、/play、/stop，
  令牌校验）。壳侧实现在 lib/magnet_engine_service.dart，
  兜底判定在 lib/magnet_engine_fallback.dart。

## 构建

```bash
python3 scripts/build_magnet_engine.py
```

脚本完成：交叉编译 .so（Go 1.26.0、NDK clang、-tags nosqlite、
链接带 -checklinkname=0 与 max-page-size 16384——两个尖刺实测
卡点，缺一不可）、从成品构建信息导出真实依赖闭包并逐个收集
LICENSE 原件拼 LICENSES.txt、生成 engine.json（逐文件 sha256）、
打 magnet-engine-<版本>.zip 并写壳侧索引 index.json。
默认产物落 ~/workspace/moyi_magnet_p2p_20261127/pack/。

桌面联调形态：`go build -tags "nosqlite moyiengineexe"` 出普通
可执行文件，配置走环境变量 MAGNET_ENGINE_CONFIG（JSON），
启动结果（端口/令牌）打到标准输出。

## 许可证

anacrolix/torrent v1.63.0（MPL-2.0）。全传递依赖（75 个模块）
已逐个审计：MPL-2.0 / MIT / BSD / Apache-2.0 / ISC，
**GPL/AGPL 零**（SPIKE.md 第一节）。MPL 义务：引擎包附
LICENSES.txt（脚本自动收集）；若日后改动任何 MPL 库文件，
被改文件须可公开获取（引擎条目页给来源链接即可）；
魔蚁本体不受 MPL 约束（文件级著佐权）。新增任何依赖先核
许可证，GPL/AGPL 零容忍。
