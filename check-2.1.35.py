#!/usr/bin/env python3
"""2.1.35 回归校验：确认这份 IPA 把 60 FPS 重新放回「投屏帧率」选项，且降级保护还在。

关键点（装机前核这几条就够）：
  1. 版本 2.1.35 / build 42；
  2. 选项文案「60 FPS（实验·发热高）」在，说明 60 已回到菜单；
  3. 选中 60 的确认框文案在，说明不是静默放开；
  4. 低电/热压力降档路径仍在（25 / 30 钳位相关文案）。

用法: python3 check-2.1.35.py <ipa 路径|解压后的 .app 目录>
"""
import plistlib
import sys
import tempfile
import zipfile
from pathlib import Path

EXPECT_SYMBOLS = {
    "CarPlayRecoveryLedger": 6,
    "diagnosticProvider": 2,
    "listenerSnapshot": 1,
    "handleControlTimeout": 1,
    "diagnosticText": 1,
    "controlStageText": 1,
    "deviceSeed": 1,
    "softStop": 1,
    "stopUnacked": 1,
    "refreshListenerIfNeeded": 1,
    "carPlayDiagnosticsText": 1,
    "exportCarPlayDiagnostics": 1,
    "lastDeviceID": 1,
    "reuseDeviceID": 1,
    "scheduleSilenceCheck": 1,
    "probeLoopback": 1,
    "retryCommand": 1,
    "carPlayRequestStarted": 1,
    "CarPlayTimeline": 2,
}

EXPECT_TEXT = [
    # 2.1.30 基线语义
    "上次 CarPlay 会话没有收干净",
    "系统确认会话结束（0x4304）",
    "0x4303 已发出但未收到 0x4304",
    "台账保留异常标记",
    "CarPlay 控制连接超时诊断",
    "本轮 CarPlay 媒体走本机回环",
    "个配件身份重建",
    "轮，下次启动会自动接着恢复",
    "第一轮没等到 0x4304，补发一次 0x4303",
    "carplay.recovery.",
    "carPlaySessionWasLive",
    # 2.1.33 诊断与外观延后
    "耗时 %@：+%.0f ms（累计 %.2f s）",
    "外观/副屏命令已延后",
    "等首帧到达后再发（不占 SETUP/RECORD 窗口）",
    "首个身份沿用上次端点 #",
    "不换身份，继续用端点 #",
    # 2.1.34 接旧账等待
    "最多等 2.5 s 的 0x4304",
    "接旧账：等满 2.5 s 没有 0x4304",
    # 2.1.35 60 FPS 回到菜单 + 确认框 + 降档说明
    "60 FPS（实验·发热高）",
    "30 FPS（推荐·均衡）",
    "25 FPS（稳·省电）",
    "20 FPS（最省电）",
    "60 FPS 是实验档",
    "选它会同时把 CarPlay 主屏请求抬到 60 FPS，采集、解码、重编码全部翻倍",
    "只在插电、前台、短时测试时用；锁屏与后台仍会自动降到 15 FPS",
    # 按钮文案（「仍然使用」「退回 30 FPS」只有 12/10 字节，Swift 小字符串优化会内联进元数据，
    # 不落在 __cstring，二进制里查不到；这里改为校验确认框日志与说明文案，避免误判）
    "投屏帧率切到 60 FPS（实验档）：CarPlay 主屏请求同步抬到 60",
    "30 FPS 是推荐档；60 FPS 是 2.1.35 重新放开的实验档",
    "锁屏与切后台一律降到 15 FPS，低电量钳到 30，热压力降到 25",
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
    if (version, build) != ("2.1.35", "42"):
        print(f"FAIL 期望 2.1.35 / 42，实际 {version} / {build}")
        ok = False

    for symbol, least in EXPECT_SYMBOLS.items():
        count = blob.count(symbol.encode())
        if count < least:
            ok = False
        print(f"{'PASS' if count >= least else 'FAIL'} {symbol}: {count} (期望 ≥ {least})")

    for text in EXPECT_TEXT:
        count = blob.count(text.encode())
        if count < 1:
            ok = False
        print(f"{'PASS' if count else 'FAIL'} 文案「{text}」: {count}")

    print("RESULT", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
