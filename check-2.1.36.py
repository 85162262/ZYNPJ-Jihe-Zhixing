#!/usr/bin/env python3
"""2.1.36 回归校验：确认这份 IPA 装的是「会自愈」的红果核心。

装机前核这几条就够：
  1. 版本 2.1.36 / build 43；
  2. Go 核心带新补丁（重绑监督循环、启动日志落盘）；
  3. Swift 桥接带 TCP 探测 / 看门狗 / 重启；
  4. 请求层带 -1004 自愈链路与带 code 的错误文案。

用法: python3 check-2.1.36.py <ipa 路径|解压后的 .app 目录>
"""
import plistlib
import sys
import tempfile
import zipfile
from pathlib import Path

# Swift 方法名会以 mangled 形式留在符号表，搜短名足够。
# 注意：probeNow / raiseFileDescriptorLimit / stopWatchdog 这几个短方法被 -O 内联掉了，
# 二进制里搜不到（测过 = 0），别写进期望，否则只会假报警；改用它们调用的 C 符号代替。
EXPECT_SYMBOLS = {
    "recoverIfNeeded": 1,
    "portIsOpen": 1,
    "startWatchdog": 1,
    "watchdog": 1,
    "getrlimit": 1,
    "setrlimit": 1,
}

# 文案按 Swift 字符串插值切段后逐段核；不写整句，避免插值把句子劈开导致假 FAIL。
EXPECT_TEXT = [
    # Swift 桥接
    "红果核心：端口 ",
    " TCP 探测不通，Stop 后重开一次",
    "，但本机 TCP 连不上",
    "红果核心：启动结果 ",
    "看门狗探测失败，自动重启",
    " 已失联，自动重启后重试请求",
    "连接红果核心失败（",
    # 应用市场入口新增探测日志
    "TCP 探测",
    # Go 核心补丁（静态库已链进主二进制）
    "hongguo core: start requested, dataDir=%s",
    "rebinding 127.0.0.1:%d",
    "hongguo core: rebound on 127.0.0.1:%d",
    "hongguo core: stop raced with rebind, aborted",
    "hongguo core: rebind failed, core stays down",
]


def find_app(path: Path) -> Path:
    if path.suffix == ".app":
        return path
    tmp = Path(tempfile.mkdtemp(prefix="zynpj-check-"))
    with zipfile.ZipFile(path) as zf:
        zf.extractall(tmp)
    for candidate in tmp.rglob("*.app"):
        return candidate
    raise SystemExit("IPA 里找不到 .app")


def binary_of(app: Path) -> Path:
    for exe in app.glob("*"):
        if exe.is_file() and exe.name == app.stem:
            return exe
    for exe in app.glob("*"):
        if exe.is_file() and not exe.suffix:
            return exe
    raise SystemExit("找不到可执行文件")


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    app = find_app(Path(sys.argv[1]))
    blob = binary_of(app).read_bytes()

    with (app / "Info.plist").open("rb") as fh:
        plist = plistlib.load(fh)
    version = plist.get("CFBundleShortVersionString")
    build = plist.get("CFBundleVersion")

    ok = True
    print(f"IPA 版本: {version} / build {build}")
    if (version, build) != ("2.1.36", "43"):
        print(f"FAIL 期望 2.1.36 / 43，实际 {version} / {build}")
        ok = False

    for symbol, least in EXPECT_SYMBOLS.items():
        count = blob.count(symbol.encode())
        if count < least:
            ok = False
        print(f"{'PASS' if count >= least else 'FAIL'} 符号 {symbol}: {count} (期望 ≥ {least})")

    for text in EXPECT_TEXT:
        count = blob.count(text.encode())
        if count < 1:
            ok = False
        print(f"{'PASS' if count else 'FAIL'} 文案「{text}」: {count}")

    print("RESULT", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
