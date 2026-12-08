# ZYNPJ 极核智行 2.1.37（未签名 IPA · 导出闪退修复 + 融合地图）

基线 = **2.1.36**。本版只修两件事：导出日志闪退、融合地图加载不出来（含「改用高德」）。

## 一、导出日志闪退（0x8BADF00D）

17:23:49 那份 `JiheDrive-2026-12-08-172349.ips` 不是代码崩溃，是 **watchdog 杀进程**：

```
termination: 0x8BADF00D  scene-update watchdog transgression
             exhausted real (wall clock) time allowance of 10.00 seconds
主线程栈：-[UIActivityViewController viewWillLayoutSubviews]
        → SHSheetPresenter present
        → SFShareSheetSlotManager sendConfiguration:completion:
        → xpc_connection_send_message_with_reply_sync   ← 卡在这里 10 秒
```

也就是：点「导出」弹出的**系统分享面板**，在 iOS 16 上向 ShareSheet 服务发同步 XPC 后一直等不到回复，主线程被卡住 10 s，系统直接 SIGKILL。跟日志内容、文件大小无关，是 `UIActivityViewController` 这条路径本身不可靠。

改法（不再走任何远程视图服务）：

1. 诊断文本直接写进 `Documents/诊断导出/ZYNPJ-CarPlay-<时间>.txt`；
2. 弹一个普通 `UIAlertController`，给「复制全部」（`UIPasteboard`）、「打开文件 App」（`shareddocuments://`）、「好」三个按钮；
3. `Info.plist` 里 `UIFileSharingEnabled` / `LSSupportsOpeningDocumentsInPlace` 本来就是开的，所以文件 App › 我的 iPhone › JiheDrive › 诊断导出 能直接看到文件。

## 二、融合地图加载不出来

17:23 的日志给了直接证据：

```
17:23:56.849  已请求媒体流 111
17:23:56.926  副屏 111 解帧异常：数据格式错误：不支持的 HEVC 配置（配置记录 0 字节：）
17:23:56.926  副屏 111 通道已关闭
```

iPhone 给副屏 111 的**第一个配置记录是 0 字节**（参数集不随配置下发，而是跟着首个关键帧带内来）。`ScreenStream.append` 拿到空记录后在 `hevcConfiguration` 里抛错，`failed = true`，整条 111 通道被判死——所以融合仪表永远等不到帧，只能显示黑底 + 仪表前景。

改法：

1. **空配置记录放行**（`ScreenStream`）：`body.isEmpty` 时只跳过这条记录，不关闭通道；H.264 参数集由解码槽从关键帧里自行吸收（`VideoParameterSets.absorb`）。
2. **首帧头部日志**：`副屏 111 首帧头部：00 00 00 01 67 …`，下次现场一眼看出是 H.264（67/65）还是 HEVC（40/42）。
3. **融合底图自动回退**（`ZeehoOutput` 的 `.fusionMap`）：副屏 111 超过 1.5 s 没有新帧时，直接用 CarPlay **主屏 110** 当底图；日志会写 `融合地图底图来源：副屏111(苹果地图)` 或 `主屏110(CarPlay 前台 App)`，切换只记一次。

## 三、能不能走高德？能，但只能走主屏

CarPlay 的仪表盘（cluster / altScreen 111）在协议上只对**苹果地图**开放：`maps:/car/instrumentcluster/map` 是苹果自己的 cluster 端点，只有 Apple Maps 在真正导航（有转向引导）时才往里推帧。高德、百度这类第三方导航 App 的 CarPlay 版本没有向 cluster 推图的能力（要苹果特批的 Instrument Cluster 能力，它们目前没做），所以：

- **走 111 走高德：不行**，不是我们不接，是手机根本不往 111 发高德的画面；
- **走高德：可以，走主屏 110**。高德在 CarPlay 里跑的时候，主屏就是它的地图；融合仪表把主屏整帧当底图铺在仪表前景图层下面，看起来就是「高德地图 + 极核仪表」。

所以本版的行为是：副屏有新鲜帧（苹果地图正在导航）优先用副屏，没有就用主屏（高德/百度/任何前台 App）。**如果只想要高德，把「副屏」开关关掉最稳**——顺带避开一个坑：17:23 日志里 iPhone 第一次 SETUP 只请求了 111、没请求 110（290 ms 后才补），副屏开着时偶发「主屏拿不到画面」；关掉副屏就不会出现。

代价说清楚：主屏底图会把高德自己的顶栏/侧栏一起带进仪表（前景图层盖住一部分），不是「纯地图」；要纯地图得等高德支持 cluster，或者我们自己做裁剪（下一版可选）。

## 怎么验证

1. 设置里点「导出诊断」：应弹「诊断已导出」的普通弹窗，不再出现系统分享面板，也不会闪退；文件 App › 我的 iPhone › JiheDrive › 诊断导出 里能看到 txt。
2. 融合模式日志应出现 `融合地图底图来源：主屏110(CarPlay 前台 App)`（副屏没帧时），仪表底图应变成 CarPlay 主屏画面（高德在跑时就是高德地图）。
3. 若开了副屏且苹果地图在导航，日志先出现 `副屏 111 首帧头部：…`，再出现 `融合地图底图来源：副屏111(苹果地图)`。

## 实车验证（2026-12-08 18:42 日志，已确认）

| 项 | 结果 |
|---|---|
| 导出诊断 | **可用**（用户实测通过，不再闪退，文件正常落盘） |
| 副屏 111 | `副屏 111 首帧头部：00 00 00 01 27 64 00 1f` → `极核副屏 111首帧解码成功：1024×600` → `副屏地图 111 已收到实时地图画面（帧 #16，1180 字节）`；空配置记录不再判死 |
| 融合底图切换 | `融合地图底图来源：主屏110(CarPlay 前台 App)` → 122 ms 后切 `副屏111(苹果地图)`；再次切模式 82 ms 完成 |
| 锁屏恢复 | `-12903` 冻结帧后 82 ms 恢复实时；`POST /feedback` 2 s 心跳稳定 |

结论：2.1.37 定为**当前稳定版**。剩余未修项与本版无关：BMS（蚂蚁 BLE）在锁屏/回前台来回切时掉线重连超时，属蓝牙链路，单独排期。

## 四、我的页新增「更新发布页」入口（build 45）

「我的 → 支持」组，在「请我喝杯咖啡」下面多一行：

| 行 | 右侧 | 点击行为 |
|---|---|---|
| 更新发布页 | `GitHub · v2.1.37`（取 `CFBundleShortVersionString`） | 打开 GitHub Releases latest：`https://github.com/85162262/ZYNPJ-Jihe-Zhixing/releases/latest` |

用 `releases/latest` 而不是写死某个 tag，以后发新版本不用改代码，这行永远指向最新一版。

同批还修了一个影响巨魔安装的问题：`JiheDriveWidget/Info.plist` 缺 `CFBundleExecutable` / `CFBundlePackageType`，TrollStore 装包时 `ldid -s Payload/JiheDrive.app` 会报 `Cannot find key CFBundleExecutable` 并以 error 175 中止。已补上并有自检项守着。

## 构建与校验

| 项 | 值 |
|---|---|
| 分支 / 提交 | `release/2.1.37` / `894af7d` |
| CI run | `48086990466`（success） |
| IPA | 16,811,426 B |
| SHA-256 | `AF571C28B6FD714E58303F92538D8D204C7A0FAD6265AF7DEA2C532DDF8A43C9` |
| 版本 | 2.1.37 / **build 45** |
| 自检 | `python check-2.1.37.py <ipa>` → RESULT PASS（4 符号 + 10 条文案 + appex 键检查 + 旧分享面板已移除） |
| 巨魔可签性 | `ldid -s Payload/JiheDrive.app` → 0（含 appex） |
