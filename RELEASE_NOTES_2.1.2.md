# ZYNPJ 极核智行 2.1.2（CarPlay 识别与应用市场 CarPlay 入口）

> 2.1.0 的 0.6 秒延迟启动 + 15 秒自动重建，在你的车上表现成「iAP2 认证/识别都过、0x4301 也发出去、7000 控制连接始终不来」的循环；同时仪表应用市场没有 CarPlay 项，进去后只能停在市场里。这个版本把启动时序退回 2.0.0 的稳定路径，并把 CarPlay 补进市场第一项。

## 修复

- **回退 2.0.3 的延迟启动**：不再等 0.6 秒创建配件端点，恢复 2.0.0 的立即 `transport.start`。
- **回退 15 秒自动重建**：去掉「未收到 7000 → 断 RTSP → 拆 iAP2 → 重建」的自动循环，避免无限断开重连。
- **恢复 30 秒控制连接超时**：给 iOS 留出正常建立 CarPlay 会话的时间。
- **启动 CarPlay 时强制退出应用市场**：`startSession()` 先 `AppScreenHost.deactivate()`，市场帧不再和 CarPlay 抢同一个 ZeehoOutput。
- **CarPlay 控制连接建立时自动退出市场**：`onControlConnected` 里再兜一次，避免市场页盖住 CarPlay。

## 应用市场

- 仪表市场第一项是 **CarPlay**，副标题「返回 iPhone 投屏 / 仪表画面」。
- 在 CarPlay 项上按 `SET` 会退出市场；已投屏只请求关键帧，未运行会重新拉起 CarPlay 会话。
- 入口顺序：CarPlay / 红果短剧 / WorkBuddy / 小游戏合集 / 天气空气 / 按键操作。
- 手机设置 → 桌面与应用管理 → 应用市场、应用商店与离线安装保持可用。

## 版本

- `CFBundleShortVersionString` 2.1.2，`CFBundleVersion` 7
- 未签名 IPA，最低 iOS 16.0
- 保留阿龙四 Tab、ZYNPG CarPlay 接收、极核仪表推流、BMS、红果 Go 核心

## 验证重点

1. 连极核热点，点「开始投屏」，确认 7000 控制连接能建立，仪表直接出 CarPlay 画面，不再反复断开。
2. 投屏成功后打开应用市场，按 BACK 或选 CarPlay 能回到 CarPlay 画面。
3. 应用市场第一项显示 CarPlay；手机设置里的应用市场、应用商店入口仍在。
4. 如果仍识别不到，先确认 `local.zynpj.jihe` 在 roothide 免检测列表里，再重启一次 App。
