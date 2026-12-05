# ZYNPJ 极核智行 2.1.3（CarPlay 首帧与市场抢屏修复）

> 2.1.2 的中控日志停在「极核媒体协商完成，等待仪表逐帧请求」之后就没有帧了。仪表收不到首帧，就不会继续请求媒体，iOS 侧的 `7000` 控制连接也一直不来。这个版本在真机等待 CarPlay 时先推一张「正在连接 CarPlay」占位帧，把媒体通道养住；同时市场打开时暂停还在等 `7000` 的配件探针。

## 修复

- **真机首帧占位**：`ZeehoOutput` 在「CarPlay 还没出画、应用市场也没打开」时，先推一张 1024×600 的「正在连接 CarPlay…」占位帧，避免仪表因为长时间收不到帧而关掉媒体会话。
- **市场与 CarPlay 握手互斥**：应用市场打开时，如果 CarPlay 还在等 `7000`，先 `sameDevice.stop()` 暂停配件探针，保留极核媒体通道给市场；回 CarPlay 时整体重启会话。
- **启动 CarPlay 先退市场**：`startSession()` 继续强制 `AppScreenHost.deactivate()`，两边不再同时抢极核输出。
- **保留 2.0.0 的连接时序**：立即创建配件端点、30 秒控制连接超时，不自动重建。
- **市场第一项 CarPlay**：按 `SET` 退出市场；已投屏只请求关键帧，暂停/未运行则重新拉起会话。

## 版本

- `CFBundleShortVersionString` 2.1.3，`CFBundleVersion` 8
- 未签名 IPA，最低 iOS 16.0
- 保留阿龙四 Tab、ZYNPG CarPlay 接收、极核仪表推流、BMS、红果 Go 核心

## 验证重点

1. 连极核热点，点「开始投屏」。仪表应先出现「正在连接 CarPlay…」，随后切到 CarPlay 画面；`7000` 控制连接应能建立。
2. 投屏成功后打开应用市场，第一项 CarPlay 按 `SET` 能回到投屏画面。
3. 如果 CarPlay 还在连接时打开市场，日志会显示「已暂停 CarPlay 连接尝试」；回 CarPlay 会重新起会话。
4. 仍识别不到时，先确认 `local.zynpj.jihe` 在 roothide 免检测列表，再重启 App 并抓新日志。
