#!/usr/bin/env python3
"""P2P 磁力引擎包构建（2026-11-28 第一步）。

做四件事：
  1. 用 Go 1.26 + NDK clang 把 engines/magnet 交叉编译成
     arm64 c-shared 引擎 .so（flags 与尖刺实测一致，缺一不可：
     -tags nosqlite、-checklinkname=0、CC/CXX 都指 NDK clang、
     max-page-size 16384 对齐）；
  2. 从成品 .so 自带的构建信息（go version -m）导出真实依赖
     闭包，逐个模块从模块缓存里收 LICENSE 原件拼 LICENSES.txt
     （MPL-2.0 文件级义务，引擎包必须附）；
  3. 生成 engine.json（逐文件 sha256/大小）并打成
     magnet-engine-<版本>.zip；
  4. 在同目录写 index.json（壳侧引擎索引格式，发布时把 zip
     传到发布页、index.json 推到 moytv 仓 engines 分支即可）。

用法：
  python3 scripts/build_magnet_engine.py [--out 目录] [--go 路径]
      [--ndk 目录] [--version 版本] [--min-app 序号]

默认输出到 ~/workspace/moyi_magnet_p2p_20261127/pack/。
只出引擎包，不碰 App 构建（App 构建仍等用户亲口令）。
"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENGINE_DIR = os.path.join(ROOT, "engines", "magnet")
ENGINE_ABI = "arm64-v8a"
ENGINE_SO_NAME = "libmagnet_engine.so"


def find_tool(explicit, candidates, name):
    if explicit:
        return explicit
    for cand in candidates:
        if os.path.exists(cand):
            return cand
    return name  # 退回 PATH 查找


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def module_cache_dir(gopath: str, module: str, version: str) -> str:
    # 模块缓存的转义规则：大写字母写成 !小写。
    escaped = re.sub(r"[A-Z]", lambda m: "!" + m.group(0).lower(), module)
    return os.path.join(gopath, "pkg", "mod", f"{escaped}@{version}")


def collect_licenses(go_bin: str, so_path: str, gopath: str) -> str:
    out = subprocess.run(
        [go_bin, "version", "-m", so_path],
        capture_output=True, text=True, check=True,
    ).stdout
    modules = []
    lines = out.splitlines()
    for i, line in enumerate(lines):
        parts = line.split()
        if len(parts) >= 3 and parts[0] in ("mod", "dep"):
            module, version = parts[1], parts[2]
            # 被 replace 的模块：构建信息在紧随的独立一行里记
            # 「=> 实际模块 实际版本」，以实际版本为准收许可证。
            if i + 1 < len(lines):
                nxt = lines[i + 1].split()
                if len(nxt) >= 3 and nxt[0] == "=>":
                    module, version = nxt[1], nxt[2]
            if version == "(devel)":
                continue  # 主模块自身（我方代码），不在依赖清单里
            modules.append((module, version))
    chunks = []
    missing = []
    for module, version in modules:
        mod_dir = module_cache_dir(gopath, module, version)
        license_text = None
        if os.path.isdir(mod_dir):
            for name in sorted(os.listdir(mod_dir)):
                if name.upper().startswith(("LICENSE", "LICENCE", "COPYING")):
                    with open(os.path.join(mod_dir, name), "rb") as fh:
                        license_text = fh.read().decode("utf-8", "replace")
                    break
        header = f"\n{'=' * 70}\n{module} {version}\n{'=' * 70}\n"
        if license_text is None:
            missing.append(f"{module} {version}")
            license_text = "(LICENSE file not found in module cache)\n"
        chunks.append(header + license_text)
    if missing:
        print("警告：以下模块没找到 LICENSE 原件：", *missing, sep="\n  ")
    return "".join(chunks)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--out",
        default=os.path.expanduser(
            "~/workspace/moyi_magnet_p2p_20261127/pack"))
    parser.add_argument("--go", default="")
    parser.add_argument("--ndk", default="")
    parser.add_argument("--version", default="1.0.0")
    parser.add_argument("--min-app", type=int, default=42)
    args = parser.parse_args()

    go_bin = find_tool(args.go, [
        os.path.expanduser("~/workspace/tools/go1.26.0/bin/go"),
    ], "go")
    ndk_bin = find_tool(args.ndk, [
        os.path.expanduser(
            "~/workspace/tools/android-sdk/ndk/28.2.13676358/"
            "toolchains/llvm/prebuilt/linux-x86_64/bin"),
    ], "")
    if not ndk_bin:
        print("找不到 NDK clang 目录，用 --ndk 指定", file=sys.stderr)
        return 2
    cc = os.path.join(ndk_bin, "aarch64-linux-android21-clang")
    cxx = os.path.join(ndk_bin, "aarch64-linux-android21-clang++")

    os.makedirs(args.out, exist_ok=True)
    build_dir = os.path.join(args.out, "build")
    os.makedirs(build_dir, exist_ok=True)
    so_path = os.path.join(build_dir, ENGINE_SO_NAME)

    env = dict(os.environ)
    env.update({
        "GOOS": "android",
        "GOARCH": "arm64",
        "CGO_ENABLED": "1",
        "CC": cc,
        "CXX": cxx,
        "GOPROXY": "off",
    })
    print("编译引擎 .so …")
    subprocess.run(
        [go_bin, "build", "-buildmode=c-shared", "-tags", "nosqlite",
         "-ldflags",
         "-s -w -checklinkname=0 -extldflags=-Wl,-z,max-page-size=16384",
         "-o", so_path, "."],
        cwd=ENGINE_DIR, env=env, check=True,
    )
    with open(so_path, "rb") as fh:
        so_bytes = fh.read()
    print(f"引擎 .so：{len(so_bytes)} 字节，sha256 {sha256_hex(so_bytes)}")

    gopath = env.get("GOPATH") or os.path.expanduser("~/go")
    licenses = collect_licenses(go_bin, so_path, gopath)

    engine_json = {
        "id": "magnet",
        "name": "P2P 磁力引擎",
        "version": args.version,
        "minAppVersion": args.min_app,
        "description": "磁力边下边播引擎（anacrolix/torrent，MPL-2.0），"
                       "独立进程运行，失败自动回落 115 网盘。",
        "files": [{
            "abi": ENGINE_ABI,
            "file": f"{ENGINE_ABI}/{ENGINE_SO_NAME}",
            "sha256": sha256_hex(so_bytes),
            "size": len(so_bytes),
        }],
    }

    zip_name = f"magnet-engine-{args.version}.zip"
    zip_path = os.path.join(args.out, zip_name)
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("engine.json", json.dumps(
            engine_json, ensure_ascii=False, indent=2))
        zf.writestr(f"{ENGINE_ABI}/{ENGINE_SO_NAME}", so_bytes)
        zf.writestr("LICENSES.txt", licenses)
    with open(zip_path, "rb") as fh:
        zip_bytes = fh.read()
    print(f"引擎包：{zip_path}，{len(zip_bytes)} 字节，"
          f"sha256 {sha256_hex(zip_bytes)}")

    index = {
        "engines": [{
            "id": "magnet",
            "name": "P2P 磁力引擎",
            "version": args.version,
            "url": "",  # 发布时填发布页直链
            "sha256": sha256_hex(zip_bytes),
            "size": len(zip_bytes),
            "description": engine_json["description"],
        }],
    }
    with open(os.path.join(args.out, "index.json"), "w") as fh:
        json.dump(index, fh, ensure_ascii=False, indent=2)
    print("索引：", os.path.join(args.out, "index.json"))
    print(json.dumps({
        "soBytes": len(so_bytes),
        "soSha256": sha256_hex(so_bytes),
        "zipBytes": len(zip_bytes),
        "zipSha256": sha256_hex(zip_bytes),
    }))
    return 0


if __name__ == "__main__":
    sys.exit(main())
