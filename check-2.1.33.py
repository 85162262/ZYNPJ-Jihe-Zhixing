#!/usr/bin/env python3
"""2.1.33 回归校验：确认这份 IPA 是「2.1.30 时序 + 只加诊断」的那一版。

要点：2.1.33 不引入任何 2.1.31 / 2.1.32 的时序改动，所以既要查到 2.1.30 的恢复代码还在，
也要查到 2.1.33 新加的三样东西（延后外观命令、毫秒日志、建立耗时打分）。

用法: python3 check-2.1.33.py <ipa 路径|解压后的 .app 目录>
"""
import plistlib
import sys
import tempfile
import zipfile
from pathlib import Path

EXPECT_SYMBOLS = {
    # 2.1.30 的恢复链路（必须还在）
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
    # 2.1.33 新增：建立耗时打分
    "CarPlayTimeline": 2,
}

EXPECT_TEXT = [
    # 2.1.27 – 2.1.30 台账 / 接旧账 / 诊断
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
    "沿用上次端点",
    "旧会话已结束（0x4304）",
    "旧端点没有可收尾的会话",
    "系统没有受理",
    "监听器自连测试",
    "0x4300 原始负载",
    "复制解卡命令",
    "launchctl reboot userspace",
    "carplay.recovery.lastDeviceID",
    "carplay.recovery.lastName",
    "carplay.recovery.lastRotation",
    # 2.1.30 事件命令闭环 + 热点偶发弹窗
    "应答未带 CSeq，按发送序号匹配",
    "被 408/503 拖超时，已补发一次",
    "已在极核网段（本机 ",
    "本次启动你已取消过加入热点，不再重复弹窗",
    # 2.1.33 外观/副屏命令延后到首帧
    "外观/副屏命令已延后",
    "等首帧到达后再发（不占 SETUP/RECORD 窗口）",
    # 2.1.33 建立耗时打分（格式串会原样留在二进制里）
    "耗时 %@：+%.0f ms（累计 %.2f s）",
    "建端点完成（身份 #",
    "接旧账：等满 5 s 没有 0x4304",
    "首帧（视频访问单元 1）",
    # 2.1.33 文案统一
    "首个身份沿用上次端点 #",
    "不换身份，继续用端点 #",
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
    if (version, build) != ("2.1.33", "40"):
        print(f"FAIL 期望 2.1.33 / 40，实际 {version} / {build}")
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
