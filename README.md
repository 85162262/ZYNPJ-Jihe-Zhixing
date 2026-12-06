# ZYNPJ 极核智行 · 2.1.15

极核（ZEEHO）AE5i Pro 车主的自用 iOS 客户端。外壳沿用阿龙 `along-zhuan-yong` 的四 Tab，第二页整体替换为 ZYNPG 的同机 CarPlay 接收与极核仪表推流，保留 BMS 电池页，并把红果 Go 核心静态链接进主二进制。

2.1.x 这条线做的是两件事：把「上车自动投屏」真正打通（蓝牙自动唤醒、快捷指令、打开即投屏），以及把投屏时的功耗和发热压下来（主屏 30 FPS + 极核重编码 30 FPS）。

> 非官方客户端。极核接口、CarPlay/iAP2 与投屏协议都可能随系统或车辆固件变更；本项目仅供个人自用，请勿商用或分发。

## 版本与下载

| 项目 | 内容 |
|---|---|
| 当前版本 | **2.1.15 (build 21)** |
| 安装包 | [Releases · v2.1.15](https://github.com/85162262/ZYNPJ-Jihe-Zhixing/releases/tag/v2.1.15) |
| IPA | `ZYNPJ-Jihe-2.1.15-unsigned.ipa` |
| 大小 | 16,717,000 字节 |
| SHA-256 | `0B8387A8DE0720865DCDD8DADB84412419C5215E3FD5F92B3BAF8505D963BDCE` |
| 上一稳定版 | [v2.1.8](https://github.com/85162262/ZYNPJ-Jihe-Zhixing/releases/tag/v2.1.8)（CarPlay 回退到 2.0.0 可用路径） |
| 系统 | iOS 16.0 起，仅 iPhone，arm64 |
| Bundle ID | `local.zynpj.jihe` |
| 小组件 | `local.zynpj.jihe.widget`，iOS 16.2 起 |
| 显示名 | `ZYNPJ 极核智行` |
| 实车验证 | 2026-12-06 18:11，iPhone + 极核 AE5i Pro，1024×600 H.264 30 FPS，全程未重启手机 |

IPA 为无签名包，需要 TrollStore、Sideloadly、AltStore 等工具自签安装。免费证书通常 7 天有效。

## 更新日志

### 2.1.15（build 21，2026-12-06，当前 Latest）

**主题：CarPlay 会话自动重建，不用再为连不上而重启 iPhone。**

- 根因：上一次 CarPlay 会话异常结束后，iPhone 的 `carplayd` 会保留残留会话。新的 `0x4301` 请求照常发出、`0x4300` 也正常回，但 iOS 始终不来连 `手机IP:7000`，只有重启手机才能清掉守护进程内存里的这条残留。
- 8 秒内没等到控制连接，自动向系统发送 `0x4303` 结束旧会话（仅在上一次确实建立过会话时发送，用本地标记判断，避免误发）。
- 随后销毁并重建 CoreAccessories 本机配件端点，再换一整套配件身份（端点标识 / MAC / 序列号）重新握手，最多 3 轮，约 26 秒。
- 正常结束会话时也会补发停止指令，让下一次开局就是干净的。
- 失败文案改为「先关开蓝牙再重试，仍不行再重启」，不再把重启当成唯一出路。

实车验证（18:11 日志）：第 1/3 次端点就建立控制连接，1 秒内走完 pair-setup → pair-verify → auth-setup → SETUP → RECORD，1024×600 @ 30 FPS 正常出画；按键转发、Siri、夜间外观、关键帧恢复全部正常，全程未重启手机。自动重建只是兜底。

### 2.1.14（build 20）

- 修复自动唤醒引擎从未启动的 bug：`AppAutoStartCoordinator.bootstrapOnLaunch()` 现在在 App 启动时真正调用，经典蓝牙路由监听、BLE 待连接、OBD 复用触发整条链路才生效。
- 支持 `zynpgjh://start` / `zynpgjh://stop`：`Info.plist` 里的 URL Scheme 终于有人在 `RootView.onOpenURL` 里处理。
- 自动唤醒受理后广播通知，`MainTabView` 直接切到投屏页，不再需要手动点第二个 Tab。
- 新增 `shouldOpenMirrorOnLaunch`：已绑定车机、且当前已在极核同 /24 网段时，打开 App 直接进投屏页并自动开始。
- 设置页显示「自动唤醒引擎：已就绪 / 未启动」，「立即测试」改走真实链路。

### 2.1.13（build 19）

- 打开 App 自动投屏的初版实现：启动时若已在极核热点网段，`ReceiverViewController` 在首次 `viewDidAppear` 后 0.8 秒自动触发。

### 2.1.12（build 18）

- 冷启动 bootstrap、URL Scheme 处理、引擎状态显示、测试按钮走真实链路。
- 页脚文案改成诚实描述 iOS 限制，不再宣称「锁屏也能全自动」。

### 2.1.11（build 17）

- 主屏请求 30 FPS + 极核重编码 30 FPS，真正两端减半；码率 6 Mbps → 3.5 Mbps。
- 保留「投屏期间屏幕常亮」：后台 `VideoToolbox -12903` 是必然，屏幕不能交给系统自动锁。

### 2.1.10（build 16，未发布）

- 60 FPS 主屏兜底版，仅用于排除 30 FPS 变量，未对外发布。

### 2.1.9（build 15，未发布）

- 第一次把主屏降到 30 FPS 并允许自动锁屏；实车遇到「0x4301 连发但 7000 不建连」，当时误判为 30 FPS 不可用。重启 iPhone 后同一份代码正常，由此定位到 CarPlay 会话缓存问题。

### 2.1.8（build 14，上一稳定版）

- 把 CarPlay 核心完整回退到 2.0.0 的可用路径，保留 2.1.x 的 UI、应用市场、BMS、红果。
- 实车验证正常，是第一个发布为 Latest 的 2.1.x 版本。

### 2.1.1 – 2.1.7（试验线，未发布）

- 围绕 iAP2 与 CarPlay 建连做过的兼容性试验：Ed25519 公钥、`280.33.8`、去掉 group 0、广播 `_airplay._tcp`、蓝牙端点 `0x5702`/`0x4E0E` 等。
- 均未解决 7000 不建连的问题，代码已回退，只保留结论：**问题在 iPhone 侧会话状态，不在配件声明**。

### 2.0.0（基线）

- 四 Tab 合并：车辆 / 投屏 CarPlay / 骑行 / 我的，BMS 与红果核心并入，实车可用。

## 功能总览

| Tab | 主要能力 |
|---|---|
| **车辆** | 3D 车辆主视觉、背景视频/壁纸/主题、电量续航、胎压电池、充电中心、寻车/鸣笛/坐垫/开关锁、位置地图与导航、消息、签到、车辆管理、真实续航预估 |
| **投屏CarPlay** | 同机 CarPlay 接收、MFi/iAP2 认证、RTSP 7000、极核 10922/10711/10710 推流、30/60 FPS、三种仪表模式、仪表应用市场、音频路由、蓝牙自动唤醒、打开即投屏、会话自动重建、把件控制 |
| **骑行** | 本月里程与次数、全部行程、轨迹列表、2D/3D 回放、速度曲线、急刹/压弯估算 |
| **我的** | 极核账号、签到积分、车辆管理、电池信息、外观、车辆主题、仪表壁纸、支持、退出登录 |

## 1. 车辆

- **登录**：手机号验证码，或直接粘贴 Token。
- **车辆主视觉**：SceneKit / ModelIO 渲染 3D 车辆，支持旋转、缩放、切换车模；可换背景视频、静态壁纸、主题配色。
- **状态卡**：电量、剩余续航、总里程、胎压、电池状态、充电状态、最后位置、更新时间。
- **车控**：寻车（鸣笛/闪灯）、开启坐垫、开关锁。首次执行有风险确认，确认一次后不再重复提示。
- **充电中心**：本月充电次数、度数、费用；按实时功率累计；可设电价；充满提醒支持 Bark 推送；附近充电站按 1/3/5 km 筛选，一键跳高德导航。
- **电池与胎压**：电池详情、胎压详情、充电状态、单体/温度等信息。
- **车辆设置**：读取并下发官方车辆设置项，与官方 App 同步生效，部分项目要求车辆在线。
- **消息与签到**：车辆消息收件箱、每日签到、积分/帖子/粉丝/获赞。
- **车辆管理**：多车切换、共享车辆入口、车辆最后位置。
- **位置与导航**：车辆位置地图，支持高德/百度/腾讯/苹果/Google 地图坐标系转换与跳转导航。
- **真实续航预估**：连接 BMS 后按电量下降自动学习；约每下降 2% SOC 保存一段；支持本地 JSON/CSV、钥匙串备份、重装恢复；累计下降满 100% 且至少 2 段后标记“精准”，否则显示“参考”。

## 2. 投屏 CarPlay

### 2.1 同机 CarPlay 接收链路

- 本机创建 Wi-Fi 配件端点（transport type 2），通过 iAP2 与 iPhone 建立配件会话。
- 默认从本机 Keychain 载入 MFi 证书，启动时自动把内置 authentication 证书导入 Keychain；也支持从文件导入 `certificate.p7b` + `identity.pk8` / `private.x963`。
- 完整走通 `0xAA00/0xAA01/0xAA02/0xAA03/0xAA05` 配件认证，`0x1D00/0x1D01/0x1D02` 配件识别，`0x4300` CarPlay 可用，`0x4301` 启动会话。
- 原生 RTSP 监听 `0.0.0.0:7000`，iPhone 直连手机当前 Wi-Fi 地址的 7000 端口；不依赖 Bonjour 服务发现。
- 极核侧同时监听/连接：`10922` 会话控制、`10711` 媒体控制、`10710` 媒体数据、`10930` 探针。
- 媒体身份回显、1024×600 能力协商、H.264 直通；断线自动重连。
- **会话自动重建（2.1.15）**：8 秒等不到控制连接即发 `0x4303` 结束旧会话、重建配件端点、轮换配件身份，最多 3 轮；仍失败才停止推流并提示关开蓝牙或重启。

### 2.2 画面与仪表模式

- 默认 **1024×600 @ 30 FPS H.264**（2.1.11 起），设置里可切 60 / 30 / 25 FPS；分辨率、图标大小（125/200/250/300 mm 物理宽度）可调。
- 30 FPS 时码率约 3.5 Mbps，60 FPS 约 6 Mbps，25 FPS 约 2.5 Mbps；热压力 `.serious/.critical` 或低电时会自动再降一档。
- **融合地图仪表**：苹果原生副屏 `altScreen` 111 地图 + OBD/BMS 实时数据合成，显示速度、SOC、功率、扭矩、转速、控制器温度、电池温度、SOH、总里程、小计、转向灯/大灯等。
- **全屏数字仪表**：电量、电气、驱动、电机、扭矩、剩余能量、总里程、小计、SOH 等全屏布局。
- **CarPlay + 悬浮条**：CarPlay 主画面叠加 HUD 悬浮条；把件可呼出快捷菜单（播放/暂停、切换音频优先级、系统音频面板、蓝牙通道校准、切换仪表样式、返回 CarPlay）。
- 主屏视频流 110 直接转发至极核推流引擎；副屏 111 用于融合地图。副屏 HEVC 解析目前不完整，遇到配置错误会自动关闭 111 并回退到 110。

### 2.3 仪表应用市场

在 CarPlay 画面里提供车机应用市场，用把件上下/SET/BACK 操作：

- **红果短剧**：推荐、排行榜、剧场/上新日历、历史观看、收藏、我的预约、选集、续播、扫码登录；Go 核心本地提供接口，AVPlayer 拉帧后直接进仪表推流。
- **WorkBuddy**：网页登录，支持语音或键盘输入；AI 问答与车控指令，包括打开/退出市场、打开红果/榜单/历史/剧场/收藏/预约、收藏/取消收藏、预约/取消预约、播放/暂停、上一集/下一集、返回、登录/退出、帮助。
- **小游戏合集**：贪吃蛇、2048、俄罗斯方块。
- **天气空气**：实时天气、AQI、三天预报。
- **按键操作**：把件键位一览，按键映射可配置。

### 2.4 音频与后台

- 默认音频优先级：**耳机 > 车机 > 手机**；支持 A2DP 允许与抢回。
- 极核 Wi-Fi 投屏只传画面，音乐与导航播报走 iOS 音频通道。
- 后台静音保活使用混音模式，不抢占音乐焦点；支持锁屏继续推流。
- 后台模式：`audio`、`external-accessory`、`bluetooth-central`。
- 音频通道可手动校准：当前蓝牙设备名称不含车机关键词时，可指定它属于耳机还是车机。

### 2.5 自动唤醒与自动投屏

三条入口，按可用性从高到低：

1. **BLE 后台唤醒**（唯一支持锁屏/后台的）：绑定车机 BLE 后，iPhone 在后台被 CoreBluetooth 状态恢复拉起，触发启动流程；若此时不在极核网段会先等网，受理时若 App 不在前台会发一条本地通知，点开即进投屏页。
2. **经典蓝牙路由变化**（App 驻留时有效）：绑定 `ZEEHO-...` 后，音频路由切到车机即触发；App 被系统清掉后这条路不会响，iOS 不会为经典蓝牙唤醒代码。
3. **快捷指令 / URL Scheme**：`zynpgjh://start`、`zynpgjh://stop`，或 App Intent「启动极核 CarPlay」。解锁状态下可零点击直接出画面。

补充行为：

- 冷启动即装载自动唤醒引擎（2.1.14），设置页能看到「自动唤醒引擎：已就绪」。
- 打开 App 时若已在极核同 /24 网段，直接切投屏页并在 0.8 秒后自动开始（2.1.14）。
- 离开极核热点达到设定时间自动关闭 CarPlay。
- 退出前可发送导航接管指令，通知高德/苹果地图结束行程。
- **锁屏限制**：iOS 不允许在锁屏时把 App 拉到前台，后台也无法使用 VideoToolbox 编码（`-12903`），所以「锁屏零点击出画面」做不到；锁屏下的上限是自动识别 + 一条通知 + 点一次。

### 2.6 网络、证书与调试

- Wi-Fi 绑定：SSID/密码、开放网络、扫一扫识别极核投屏二维码、多网络保存、当前 Wi-Fi 读取、自动切换。
- MFi 证书：内置证书自动导入；外部证书多选导入；证书状态查看。
- Wi-Fi 固件 OTA 入口。
- 运行日志、应用市场日志（市场/红果/WorkBuddy/小游戏/天气/按键分类）。
- 局域网投屏模拟器：把 1024×600 画面推到同一局域网 PC 的 Soft_Tool，不需要极核仪表和极核热点，用于调试应用市场与 WorkBuddy。
- OBD：绑定极核 I6328A 透传模块（XLCX/XLBLE/I6328/BLE 前缀或 FFE0 服务），订阅 FFE2 实时车况，为融合仪表提供速度、功率、扭矩、转速、温度等数据。

## 3. 骑行

- 本月里程、骑行次数、骑行分析。
- 全部行程列表，支持多选。
- 轨迹回放：2D/3D 地图、播放速度、速度曲线拖动定位、起点/终点/出发时间。
- 急刹/压弯按 GPS 轨迹估算，非车机 IMU 原始值；轨迹点约 10 秒一个，路线会有折角。

## 4. 我的

- 极核账号资料：昵称、头像、签名、UID、积分、帖子、粉丝、获赞。
- 签到面板与自动签到。
- 车辆管理、电池信息、最后位置。
- 外观：浅色 / 深色 / 自动。
- 个性化：车辆背景主题、仪表壁纸。
- 支持：请我喝杯咖啡。
- 退出登录。

## 5. 电池与 BMS

入口：`投屏CarPlay → 设置 → 电池与 BMS`。只读接入，不修改保护板参数。

| 板型 | 协议/通道 | 支持与限制 |
|---|---|---|
| 蚂蚁 ANT | FFE0/FFE1 | 实时电压、电流、功率、SOC、容量、剩余、单体、温度、压差、保护/告警 |
| 彦阳 YYBMS | B 代 / 旧 A | B 代基础布局；旧 A 电流方向与 SOC 未确认，相关值隐藏 |
| 极空 JK | JK02 24S/32S、JK04 | JK04 仅单体、总压、均衡，不提供电流或 SOC |
| 蓝宝 | FA50 双表 | 总压、电流、SOC、温度等；没有逐串网格、MOS、SOH |
| 陆行 | EM2APP / EM02 | 总压、电流、功率、SOC、最多 30 串、有效温度、中继信息；剩余容量按 SOC × 额定容量；无保护控制/SOH；待真机验证 |
| 嘉佰达 JBD | 经典 DD、FF00/FFE0 | 只读；需要登录的模块可填自己的密码与真实 MAC，不修改设备密码 |

- 实时参数只显示最近 5 秒内有效数据；锁屏或 BLE 断开后保留最后一次读数最多 5 分钟。
- 支持自动回连、忘记设备、手动指定板型。
- BMS 数据会叠加到 CarPlay 视频帧，手机端与仪表端同时可见。
- 连接不上时先断开其他 BMS App，再扫描。

## 6. 红果 Go 核心

- `Frameworks/HongguoCore.a` 是 `hongguo-tv` Go 核心的 iOS arm64 c-archive，导出 `HongguoCoreStart(int, char*)` 与 `HongguoCoreStop(void)`。
- 通过 `-Wl,-force_load` 静态链接进主二进制，进程内启动本地 HTTP 服务（127.0.0.1），数据目录在 App 沙盒。
- 未链接核心时 App 仍可构建，应用市场显示“核心未安装”，不会启动崩溃。
- CI 会先 clone `hongguo-tv`、应用 `HongguoCorePatch/ios_export.go`、修正 iOS build tag，再用 Go 1.25 编译 arm64 c-archive，然后构建 App。

## 7. iPhone 小组件与实时活动

- 桌面小组件：SOC、剩余续航、今日里程/时长、充电/坐垫状态、胎压、积分与连签。
- 交互按钮：开关锁、打开坐垫、寻车（App Intent）。
- 充电实时活动：锁屏/灵动岛显示 SOC、续航、本次充电功率/度数/费用、本月充电统计；iOS 16.2 起。

## 8. 构建

### 环境

- macOS + Xcode（CI 使用 `macos-15-intel`）
- XcodeGen
- Go 1.25.x（仅编译红果核心时需要）
- iOS Deployment Target 16.0

### CI

`.github/workflows/build-zyjpj.yml` 仅支持手动触发：

1. checkout；
2. clone `hongguo-tv`，应用 `HongguoCorePatch/ios_export.go`，修正 `media_cache_lease_*.go` 的 iOS build tag；
3. Go 1.25 编译 `Frameworks/HongguoCore.a`；
4. `xcodegen generate`；
5. `xcodebuild` Release，`CODE_SIGNING_ALLOWED=NO`；
6. 打包 `Payload/JiheDrive.app` 为 `ZYNPJ-Jihe-v2-unsigned.ipa` 并上传 artifact。

手动触发（把 `--ref` 换成要构建的分支，2.1.9–2.1.15 都在 `perf/2.1.9-power`）：

```bash
gh workflow run build-zyjpj.yml --repo 85162262/ZYNPJ-Jihe-Zhixing --ref perf/2.1.9-power
```

### 本地构建

```bash
# 1. 准备红果核心（二选一）
#    a) 直接用 CI 产物 Frameworks/HongguoCore.a
#    b) 按 workflow 的步骤本地编译
# 2. 生成工程
xcodegen generate
# 3. 无签名构建
xcodebuild -project JiheDrive.xcodeproj -scheme JiheDrive \
  -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  ONLY_ACTIVE_ARCH=NO ARCHS=arm64 build
# 4. 打包
mkdir -p Payload out
cp -R build/Build/Products/Release-iphoneos/JiheDrive.app Payload/
zip -qry out/ZYNPJ-Jihe-unsigned.ipa Payload
```

`Frameworks/HongguoCore.a` 不入库；本地直接构建前必须自备，否则 `-force_load` 会失败。

## 9. 安装与首次使用

1. 用 TrollStore / Sideloadly / AltStore 安装无签名 IPA。
2. 首次启动授予本地网络、蓝牙、定位、麦克风、相册权限。
3. 登录极核账号，选择车辆。
4. 手机连入极核仪表热点（`ZEEHO-...`），在「投屏CarPlay → 设置 → Wi-Fi 与网络」绑定 SSID/密码；也可扫仪表二维码。
5. 确认 MFi 证书状态为已载入；默认内置证书会自动导入。
6. 「车机蓝牙自动唤醒」里绑定车机经典蓝牙或 BLE，之后连蓝牙即可自动投屏；也可以直接打开 App，若已在极核网段会自动开始。
7. BMS：`设置 → 电池与 BMS`，开启读取、扫描、选择板型并核对实时读数。
8. 红果首次使用需登录；WorkBuddy 可用网页登录或扫码。

## 10. 已知问题

- **CarPlay 会话残留**：2.1.15 起会自动发 `0x4303`、重建端点并轮换身份重试 3 次，通常不需要重启手机。若三轮仍失败，先在系统设置里关掉蓝牙再打开，再不行才重启 iPhone。
- **锁屏零点击不可行**：iOS 不允许锁屏时把 App 拉到前台，后台编码也必然 `-12903`；锁屏下只能做到「自动识别 + 通知 + 点一次」。
- **副屏 111 抢在主屏 110 之前**：开启融合地图/副屏时，iPhone 可能先请求 111，主屏 110 要等 111 失败后才起来，仪表会黑屏约 10 秒；不需要融合地图时关闭副屏可让主屏立即出画面。
- **副屏 HEVC**：altScreen 111 的 HEVC 配置解析不完整，日志会出现“不支持的 HEVC 配置”，随后自动关闭 111 并回退 110。
- **部分车机事件被拒**：夜间模式、showUI、按键事件可能返回 400/408；视频流不受影响，长按连发时偶发「iPhone 拒绝了事件命令（状态 400）」仍未修。
- **偶发 VideoToolbox -12903**：App 进入后台后编码/解码会话失效，解码可靠关键帧恢复，编码要回前台才恢复，可能瞬 freeze 一下。
- **免费证书**：`com.apple.developer.networking.wifi-info` 可能不生效，SSID 读取回退为日志与手动输入。
- **BMS 只读**：不支持改参数、校准、MOS 开关；部分板型协议未真机验证，读数异常时先核对板型。
- **无签名 IPA**：不保证长期可用；iOS 升级、证书过期、极核固件变更都可能导致失效。

## 11. 分支与版本

| 分支/标签 | 说明 |
|---|---|
| `main` | 2.0.x 与 2.1.2 的整合线，含应用市场入口与离线 zapp 商店，README 与文档以这里为准 |
| `perf/2.1.9-power` | 2.1.9 – 2.1.15 的功耗优化与自动唤醒线，`v2.1.11` / `v2.1.15` 的构建都出自这里 |
| `v2.1.15` | 当前 Latest：CarPlay 会话自动重建，免重启 |
| `v2.1.8` | 上一稳定版：CarPlay 核心回退到 2.0.0 可用路径 |
| `v2.0.0` | 四 Tab 合并基线 |
| 旧仓库 | `along-zhuan-yong`、`ZYNPG_JH` 保持不动 |

构建 run：2.1.15 = `47633805638`（5m35s，成功），2.1.14 = `47627754370`，2.1.8 = `47591818748`，2.0.0 = `47490076346`。红果核心构建 run：`47488447369`。

## 12. 目录

```text
JiheDrive/
  App/                     JiheDriveApp / RootView / MainTabView / CarWithinTabView
  Features/
    Login/                 手机号 / Token 登录
    Vehicle/               车辆主页、3D、电池、胎压、充电中心、续航、壁纸、消息、设置
    Ride/                  骑行首页、轨迹回放
    Map/                   车辆位置与地图跳转
    Settings/              我的、账号、签到、外观、个性化
  ZYNPGMirror/             CarPlay 接收、极核推流、BMS、应用市场、红果、WorkBuddy、音频、按键
  ZYNPGMirrorCore/         iAP2 / MFiSAP / Pairing / RTSP / OPACK / 视频与音频协议
JiheDriveWidget/           桌面小组件与充电实时活动
HongguoCorePatch/          红果 Go 核心 iOS 导出补丁
project.yml                XcodeGen 工程定义
```

## 免责

本项目是非官方自用客户端，与极核/ZEEHO 官方无关。车辆控制、投屏、BMS 读取均可能因车型、固件、iOS 版本不同而失效；使用前请确认车辆周围安全，不要在骑行中操作手机。所有账号、证书、Wi-Fi 密码与行驶数据仅保存在本机，除极核云服务、高德天气/充电站、红果内容与 WorkBuddy AI 网关等必要请求外不上传。
