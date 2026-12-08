#!/usr/bin/env python3
"""2.1.32 回归校验：核对控制连接等待窗口与接旧账端点策略是否真的编进去了。

Release 构建会把这几个 private static 小函数（markStopAcked / rotatedDeviceID 等）内联掉，
符号表里查不到，所以这里查三类别名：
  1) 会留在符号表里的类型 / 方法名；
  2) 只出现在新代码里的长中文串（≥5 字，不会被内联优化掉）；
  3) 新的 UserDefaults 键前缀。

用法: python3 check-2.1.32.py <ipa 路径|解压后的 .app 目录>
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
    "onRefreshListener": 1,
    "carPlayDiagnosticsText": 1,
    "exportCarPlayDiagnostics": 1,
    "lastDeviceID": 1,
    "reuseDeviceID": 1,
    "scheduleSilenceCheck": 1,
    "probeLoopback": 1,
    "retryCommand": 1,
    "carPlayRequestStarted": 1,
}

EXPECT_TEXT = [
    "上次 CarPlay 会话没有收干净",
    "系统确认会话结束（0x4304）",
    "0x4303 已发出但未收到 0x4304",
    "台账保留异常标记",
    "CarPlay 控制连接超时诊断",
    "控制连接超时（iAP2 链路未建立）",
    "本轮 CarPlay 媒体走本机回环",
    "个配件身份重建",
    "轮，下次启动会自动接着恢复",
    "第一轮没等到 0x4304，补发一次 0x4303",
    "carplay.recovery.",
    # 旧版单布尔键只允许出现在台账迁移分支里
    "carPlaySessionWasLive",
    # 2.1.28：重建 RTSP 监听 + 诊断报告
    "CarPlay 会话重建：确认 RTSP 控制监听",
    "监听器当前状态「",
    "监听器重建后端口变为",
    "导出 CarPlay 诊断报告",
    "ZYNPJ 极核智行 · CarPlay 诊断报告",
    # 2.1.29：接旧账 + 系统侧判定 + 自连 + 解卡
    "沿用上次端点",
    "旧会话已结束（0x4304）",
    "旧端点没有可收尾的会话",
    "系统没有受理",
    "监听器自连测试",
    "0x4300 原始负载",
    "复制解卡命令",
    "launchctl reboot userspace",
    # markAttached 是 private static 小函数，release 下会被内联，只能查 UserDefaults 键
    "carplay.recovery.lastDeviceID",
    "carplay.recovery.lastName",
    "carplay.recovery.lastRotation",
    # 2.1.30：事件命令 408 补发 + 热点弹窗收敛
    "应答未带 CSeq，按发送序号匹配",
    "被 408/503 拖超时，已补发一次",
    "已在极核网段（本机 ",
    "本次启动你已取消过加入热点，不再重复弹窗",
    # 2.1.32：热点先宽限确认再弹
    "系统已自动连上极核网段（本机 ",
    "），无需加入热点（未弹窗）",
    "宽限期已过仍未进入极核 Wi-Fi 网段（本机 ",
    "），无需加入热点",
    "自动切网被取消，但本机已在极核网段（",
    "等待 DHCP 分配极核网段地址",
    # 2.1.32：事件命令闭环 + 接旧账提速 + 解码诊断
    "夜间模式 已确认（200，CSeq ",
    "本次放弃（不影响媒体与控制）",
    "最多等 2.5 s 的 0x4304",
    "已重建解码器并请求关键帧",
    "解码器已恢复（此前连续失败 ",
    # 2.1.32：控制连接等满再判、不换身份继续用旧端点、清场前观察窗
    "不换身份，继续用端点 #",
    "控制连接在清场前到达（身份 #",
    "取消本次重建，直接接上",
    "控制连接在清场过程中到达（身份 #",
    "系统还没受理，继续等这一轮的控制连接",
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
    if (version, build) != ("2.1.32", "39"):
        print(f"FAIL 期望 2.1.32 / 39，实际 {version} / {build}")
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
