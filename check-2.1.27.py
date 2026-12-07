#!/usr/bin/env python3
"""2.1.27 回归校验：在 IPA 的可执行文件里按「符号名」核对 CarPlay 会话恢复改造是否真的编进去了。

短中文串（≤4 字）会被 Swift 编译器内联掉，查不到是正常的；这里统一查符号名 / 选择器名。

用法: python3 check.py <ipa 路径|解压后的 .app 目录>
"""
import plistlib
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

EXPECT_AT_LEAST = {
    "CarPlayRecoveryLedger": 6,
    "markStopAcked": 3,
    "markStopUnacked": 3,
    "diagnosticProvider": 2,
    "listenerSnapshot": 1,
    "rotatedDeviceID": 3,
    "rotatedName": 2,
    # 旧版单布尔键只在台账迁移分支里出现一次，不能要求为 0
    "carPlaySessionWasLive": 1,
}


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

    info = app / "Info.plist"
    with info.open("rb") as fh:
        plist = plistlib.load(fh)
    version = plist.get("CFBundleShortVersionString")
    build = plist.get("CFBundleVersion")

    ok = True
    print(f"IPA 版本: {version} / build {build}")
    if (version, build) != ("2.1.27", "34"):
        print(f"FAIL 期望 2.1.27 / 34，实际 {version} / {build}")
        ok = False

    for symbol, least in EXPECT_AT_LEAST.items():
        count = blob.count(symbol.encode())
        verdict = "PASS" if count >= least else "FAIL"
        if count < least:
            ok = False
        print(f"{verdict} {symbol}: {count} (期望 ≥ {least})")

    print("RESULT", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
