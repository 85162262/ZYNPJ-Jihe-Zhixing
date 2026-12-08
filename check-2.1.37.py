#!/usr/bin/env python3
"""2.1.37 回归校验：导出不再走系统分享面板 + 副屏 111 空配置放行 + 融合底图回退主屏。

用法: python3 check-2.1.37.py <ipa 路径|解压后的 .app 目录>
"""
import plistlib
import sys
import tempfile
import zipfile
from pathlib import Path

EXPECT_SYMBOLS = {
    "lastDecodedUptime": 1,
    "altSlotStats": 1,
    "shareddocuments": 1,
    # 设置页新增「更新发布页」行（build 45）
    "appVersionText": 1,
}

EXPECT_TEXT = [
    # 导出改成落盘 + 复制
    "已保存：文件 App",
    "打开文件 App",
    # 融合底图回退与来源日志
    "融合地图底图来源：",
    "副屏111(苹果地图)",
    "主屏110(CarPlay 前台 App)",
    # 副屏 111 首帧诊断
    "副屏 111 首帧头部：",
    # 110 提示文案（不再是"警告"）
    "提示：本次 SETUP 未包含主屏流 110",
    "若随后另一个 SETUP 补上则忽略",
    # 设置页「更新发布页」指向的 GitHub Releases latest
    "https://github.com/85162262/ZYNPJ-Jihe-Zhixing/releases/latest",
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
    if (version, build) != ("2.1.37", "45"):
        print(f"FAIL 期望 2.1.37 / 45，实际 {version} / {build}")
        ok = False

    # appex 的 Info.plist 必须声明 CFBundleExecutable，否则 ldid -s 整包会报
    # "Cannot find key CFBundleExecutable"，TrollStore 装机返回 error 175。
    appex_bad = []
    for appex in app.glob("PlugIns/*.appex"):
        with (appex / "Info.plist").open("rb") as fh:
            appex_plist = plistlib.load(fh)
        if not appex_plist.get("CFBundleExecutable"):
            appex_bad.append(appex.name)
    if appex_bad:
        print(f"FAIL appex 缺 CFBundleExecutable: {', '.join(appex_bad)}")
        ok = False
    else:
        count = len(list(app.glob('PlugIns/*.appex')))
        print(f"PASS appex CFBundleExecutable（{count} 个扩展）")

    if not plist.get("UIFileSharingEnabled"):
        print("FAIL Info.plist 未开启 UIFileSharingEnabled")
        ok = False
    else:
        print("PASS Info.plist UIFileSharingEnabled")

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

    # 分享面板必须彻底移除：UIActivityViewController 的类名不该再出现在主二进制里。
    activity = blob.count(b"UIActivityViewController")
    print(f"{'PASS' if activity == 0 else 'FAIL'} 旧分享面板已移除（UIActivityViewController 出现 {activity} 次）")
    if activity != 0:
        ok = False

    print("RESULT", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
