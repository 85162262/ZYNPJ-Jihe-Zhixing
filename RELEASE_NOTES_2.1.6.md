# ZYNPJ 极核智行 2.1.6 实验版（iOS 16 CarPlay 7000 专项，替换 2.1.5）

> 仅本地实验，不发布 GitHub Release。2.1.6 (12) 在 2.1.5 基础上修正 `0x4301` 的无线组结构。

## 2.1.5 已做

- `0x4301` param 4 带 AirPlay 接收端 Ed25519 公钥（小写 hex），与 7000 端口同一把。
- `0x4301` param 5 改为 `280.33.8`。
- 无线时不再发 group 0（USB 地址），避免 iOS 16 等 USB。
- 7000 的 `NWListener` 广播 `_airplay._tcp`，TXT 带 `deviceid/features/flags/model/protovers/pi/pk/srcvers`。
- 首页状态徽章下方常驻 `v2.1.6 (12)`。

## 2.1.6 修正

- `0x4301` 的 WirelessAttributes 里不再塞 4 字节 IPv4 地址。按协议 `0x0003` 是 link-local IPv6（UTF-8），IPv4 会被 iOS 16 当成非法 IPv6 解析，整组可能被丢弃。
- 无线组只保留 SSID / 密码 / 信道 / 安全类型；地址交给 `_airplay._tcp` 的 host 解析。
- 日志新增 `CarPlay 0x4301：port=7000，pk=xxxxxxxx…，srcvers=280.33.8`，可确认公钥已带进消息。

## 版本

- `CFBundleShortVersionString` 2.1.6，`CFBundleVersion` 12
- 未签名 IPA，最低 iOS 16.0
- 仅实验构建，不创建 GitHub Release

## 验证重点

1. 打开 App，首页状态徽章下方应显示 `v2.1.6 (12)`。
2. 开始投屏后看日志：
   - `CarPlay 0x4301：port=7000，pk=xxxxxxxx…，srcvers=280.33.8`
   - `AirPlay Bonjour 已发布：_airplay._tcp`
   - 随后应出现 `原生 RTSP 客户端已连接` / `CarPlay 控制连接已建立`
3. 如果仍然没有 7000，把 2.1.6 日志发回来；下一步补 `_raop._tcp` 与 pair-setup 日志。
