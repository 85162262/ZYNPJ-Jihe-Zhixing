# ZYNPJ 极核智行 2.1.5 实验版（iOS 16 CarPlay 7000 专项）

> 仅本地实验，不发布 GitHub Release。2.1.5 (11) 针对 iOS 16 的 `0x4301 → 7000` 建链失败做三处修改。

## 日志结论

2.1.3/2.1.4 的实车日志已经确认：

- 仪表能显示「正在连接 CarPlay…」→ 主动首帧和极核媒体通道正常。
- `0xAA00~0xAA05` 认证通过，`0x1D00~0x1D02` 识别通过。
- `0x4300` 报告传输 0/1 都可用，`0x4301` 发出后仪表 `10710/10711` 都回连，但 iPhone 始终不向 `192.168.0.50:7000` 建 TCP。
- 说明问题不再是「仪表没有首帧」，而是 **iOS 16 不接受旧的 0x4301 参数组合**。

## 2.1.5 修改

- **0x4301 补 Ed25519 公钥**：param 4 从空字符串改为 AirPlay 接收端 Ed25519 公钥（小写 hex），与 7000 端口实际使用的 `AirPlayCredentials` 是同一把。
- **0x4301 源版本改为 280.33.8**：param 5 从 `509.11` 改为 iOS 16 无线 CarPlay 使用的 `280.33.8`。
- **无线时不再带 group 0**：只发 group 1 WirelessAttributes（SSID / 密码 / 信道），避免 iOS 16 把 0x4301 当成有线传输去等 USB。
- **广播 `_airplay._tcp`**：7000 的 `NWListener` 增加 Bonjour 服务，TXT 带 `deviceid / features / flags / model / protovers / pi / pk / srcvers`，让 iOS 16 在 0x4301 后能发现 RTSP 端点。
- **版本号常驻首页**：状态徽章下方显示 `v2.1.5 (11)`。

## 版本

- `CFBundleShortVersionString` 2.1.5，`CFBundleVersion` 11
- 未签名 IPA，最低 iOS 16.0
- 仅实验构建，不创建 GitHub Release

## 验证重点

1. 打开 App，首页状态徽章下方应显示 `v2.1.5 (11)`。
2. 开始投屏后看日志：
   - `CarPlay 0x4301：port=7000，pk=xxxxxxxx…，srcvers=280.33.8`
   - `AirPlay Bonjour 已发布：_airplay._tcp`
   - 随后应出现 `原生 RTSP 客户端已连接` / `CarPlay 控制连接已建立`
3. 如果仍然没有 7000，把 2.1.5 日志发回来；下一步需要按 AirPlay pair-setup 的 `POST /pair-setup` 日志定位。
