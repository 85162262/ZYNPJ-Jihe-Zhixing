# ZYNPJ 极核智行 2.1.8 实验版（CarPlay 核心回退到 2.0.0）

> 2.0.0 的日志已证明这套本机 iAP2 路径能正常建立 CarPlay：`收到控制连接` → pair-setup → pair-verify → auth-setup → SETUP → H.264。
> 2.1.5/2.1.6 为了“修 iOS 16”改掉的 0x4301 字段和 Bonjour，反而把能用的路径改坏了。

## 2.1.8 处理

- `AccessoryMessages.startSession` 回退到 2.0.0：
  - group 0 地址保留；
  - group 1 保留 IPv4 地址；
  - param 4 为空；
  - param 5 为 `509.11`。
- `SameDeviceProbe` 回退到 2.0.0：`transportType=2`（Wi-Fi 本机端点），去掉蓝牙端点实验、0x5702/0x4E0E 处理。
- `NativeReceiver` 回退到 2.0.0：不发布 `_airplay._tcp` Bonjour，恢复“直接连 7000”。
- `DirectAccessoryTransport` / `AirPlayCredentials` 同步回退到 2.0.0。
- 保留 2.1.x 的 UI、版本号、应用市场、BMS、红果等改动。

## 版本

- `CFBundleShortVersionString` 2.1.8，`CFBundleVersion` 14
- 未签名 IPA，最低 iOS 16.0
- 仅实验构建，不创建 GitHub Release

## 验证

1. 首页状态徽章下方应显示 `v2.1.8 (14)`。
2. 开始投屏后日志应出现：
   - `收到控制连接`
   - `CarPlay 控制连接已建立，正在协商会话`
   - `Pair-Setup 已完成`
   - `视频 TCP 通道已连接`
3. 如果出现，说明 CarPlay 核心已回到 2.0.0 的正常路径。
