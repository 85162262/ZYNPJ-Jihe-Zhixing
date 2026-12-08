# ZYNPJ 极核智行 2.1.28（build 35）— 补全方案第 5 步 + 导出 CarPlay 握手日志

2.1.27 把方案第 1~4 步和「控制连接超时诊断」做完了，这一版补上剩下的两块：

## 一、真正做「重新建立 RTSP 控制监听和 iAP2 会话」

2.1.27 只重建了 iAP2 那一半：监听器如果已经在会话中途 `failed` / 被取消，重建 iAP2 也没人拨 7000。

- `NativeReceiver` 记住最近一次 `start()` 的 `configuration` / `identity`，新增
  `refreshListenerIfNeeded(completion:)`：
  - 监听器还活着（`listenerPhase == "就绪"` 且有端口）→ 直接回传当前端口；
  - 已 `failed` / `取消` / 从未就绪 → `listenerPhase = "重建中"`，`generation` 换新，
    用原端口重新 `listen()`，成功后回传（端口被占用时自动换端口）。
- `SameDeviceProbe` 新增 `onRefreshListener`：每次重建 iAP2 之前（第 2~4 轮）先走这一步，
  拿到端口后更新 `configuration.port`——**后续 0x4301 用新端口**，不再对着旧端口发请求。
- 兜底：3.2 秒没回音就按原端口继续重建 iAP2，避免卡死在监听器上。

日志新增两行：
```
CarPlay 会话重建：确认 RTSP 控制监听
CarPlay 会话重建：RTSP 监听器当前状态「失败：…」，就地重新监听
RTSP 监听器重建后端口变为 7001，后续 0x4301 改用新端口
```

## 二、把方案第三节要的那份日志做成可导出文件

方案要的是「本机 iAP2 链路 / 配件认证 / 配件识别 / 0x4300 / 0x4302 / 0x4303 / 0x4304 /
CarPlay 会话请求 / CarPlay 控制连接 / 原生 RTSP 监听器 / 会话启动超时」这一串。
这些本来就在运行日志里，现在设置 → 运行日志新增「导出 CarPlay 诊断报告」：

- 生成 `ZYNPJ-CarPlay-yyyyMMdd-HHmmss.txt` 到临时目录，走系统分享面板，可以直接发微信/存文件；
- 内容：版本与 build、系统型号与 iOS 版本、当前连接阶段与顶栏状态、
  **恢复台账摘要**（`上次会话未收尾 · 已连续 N 轮未成功 · 下一轮身份 #K · 停在「…」`）、
  `RTSP 监听器=就绪(端口 7000) · 控制连接=n · 会话=n · 媒体链路=…`、
  最近 200 条运行日志全文。

配合 2.1.27 的超时诊断行，一份 txt 就能判断停在哪一层。

## 三、没动的部分

- 0x4304 才清台账、首轮就轮换 DeviceID、跨启动 `round`/`deviceSeed`、4 轮重建、iAP2 状态清零：
  全部沿用 2.1.27。
- VideoToolbox 的 `-12903` 仍未处理，等恢复链路实车通过后单独修。
- RSA 身份证书与配对密钥不动。

## 四、验证

```bash
python3 check-2.1.28.py ZYNPJ-Jihe-v2-unsigned.ipa
```

应当 PASS 新增的这几项：

- 符号：`refreshListenerIfNeeded`、`onRefreshListener`、`carPlayDiagnosticsText`、`exportCarPlayDiagnostics`
- 文案：`CarPlay 会话重建：确认 RTSP 控制监听`、`RTSP 监听器重建后端口变为`、
  `导出 CarPlay 诊断报告`、`ZYNPJ 极核智行 · CarPlay 诊断报告`
- 版本 2.1.28 / 35

实车：
1. 正常连接 → 日志出现 `原生 RTSP 监听器已在端口 N 就绪`，控制连接建立后台账归零；
2. 故意断开（拔车电）后再来 → 第 2~4 轮应出现「确认 RTSP 控制监听」；
3. 在会话中途把监听器打挂（或端口被占）再重连 → 应看到「就地重新监听 / 端口变为 M」；
4. 设置 → 运行日志 → 导出 CarPlay 诊断报告，txt 里能同时看到 iAP2 与 RTSP 两段。

## 五、回滚

```bash
git revert <2.1.28 提交>
# 或回到 2.1.27：
git checkout 2d2c413 -- JiheDrive/ZYNPGMirror/NativeReceiver.swift
git checkout 2d2c413 -- JiheDrive/ZYNPGMirror/SameDeviceProbe.swift
git checkout 2d2c413 -- JiheDrive/ZYNPGMirror/ReceiverViewController.swift
git checkout 2d2c413 -- JiheDrive/Info.plist
```
