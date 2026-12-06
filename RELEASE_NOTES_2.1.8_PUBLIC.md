# ZYNPJ 极核智行 2.1.8

**CarPlay 已恢复正常投屏。** 这一版把 CarPlay 核心完整回退到 2.0.0 的可用路径，同时保留 2.1.x 的 UI、版本号、应用市场、BMS、红果等改动。

## 修复内容

- `0x4301` 回退到 2.0.0 的可用布局：group 0 地址 + group 1（SSID/密码/信道/IPv4）+ param 4 空 + param 5 `509.11`
- 传输端点回退到 `transportType=2`（Wi-Fi 本机端点），不再尝试蓝牙端点
- 不再发布 `_airplay._tcp` Bonjour，恢复 2.0.0 的“直接连 7000”路径
- 修复 2.1.5～2.1.7 因改 `0x4301`/Bonjour 导致的 CarPlay 回退问题

## 实车验证

2.1.8 实车日志已确认：

- `收到控制连接`
- `CarPlay 控制连接已建立，正在协商会话`
- `Pair-Setup 已完成` / `Pair-Verify 已通过`
- `视频 TCP 通道已连接`
- `极核主屏首帧解码成功：1024×600`

## 版本与安装

- 版本：`2.1.8 (14)`
- 最低系统：iOS 16.0
- 未签名 IPA，请用 TrollStore / AltStore 自签安装
- SHA-256：`768957CC6F598C53A9B3EAEF41A60879D9B3237EA8ADC7B9D4B5C607DBE7168F`
- 文件大小：16,710,232 B
