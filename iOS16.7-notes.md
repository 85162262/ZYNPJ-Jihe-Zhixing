# 极核智行（JiheDrive）iOS 16.7 适配说明

把上游 `chenyulong1130/jihe-drive-ios`（最低 iOS 17）降到 **iOS 16.7** 部署目标，目标机 iOS 16.7.2 可直接安装运行。

---

## 1. 结论

上游代码里真正卡在 iOS 17 的只有 5 处 API，其余 SwiftUI/UIKit 用法在 iOS 16 上都成立。已全部收敛：

| # | 位置 | 原写法 | 改后 | 卡点原因 |
|---|---|---|---|---|
| 1 | `project.yml:5` / `:13` | `iOS: "17.0"` / `IPHONEOS_DEPLOYMENT_TARGET: "17.0"` | `"16.7"` | 部署目标就是最低系统 |
| 2 | 26 处调用点 | `.onChange(of: x) { _, v in … }` | `.onChange(of: x) { v in … }` | 两参数闭包是 iOS 17 新增，16 上不存在 |
| 3 | `App/MainTabView.swift` | `.sensoryFeedback(.selection, trigger: tab)` | `Haptics.selection()`（UISelectionFeedbackGenerator） | `.sensoryFeedback` 是 iOS 17 |
| 4 | `Core/Design/PowerButton.swift:35`、`Features/Vehicle/VehicleView.swift:577` | `.contentTransition(.symbolEffect(.replace))` | `.symbolReplaceTransition()` | `.symbolEffect` 过渡是 iOS 17 |
| 5 | `JiheDriveWidget/JiheDriveWidget.swift:113` | `.containerBackground(for: .widget) { … }` | `.widgetContainerBackgroundCompat { … }` | WidgetKit 该 API 是 iOS 17（16 上用 `.background` 兜底） |
| 6 | `JiheDriveWidget/JiheDriveWidget.swift:559` | `.contentMarginsDisabled()` | 删除 | iOS 17 的 WidgetConfiguration 修饰符，16 上不可用 |

新增两个兼容文件：

- `JiheDrive/Core/Design/iOS16Compat.swift`：`Haptics.selection()` + `.symbolReplaceTransition()`
- `JiheDriveWidget/WidgetCompat16.swift`：`.widgetContainerBackgroundCompat`

改动的 26 处 `.onChange` 分布：

```
App/MainTabView.swift 1        App/RootView.swift 3
Core/Design/AppleUI.swift 3    Features/Mirror/MirrorView.swift 2
Features/Settings/SettingsView.swift 1     Features/Vehicle/BatterySheet.swift 1
Features/Vehicle/DashboardWallpaperSheet.swift 1   Features/Vehicle/HeroStage.swift 2
Features/Vehicle/ThemeSheet.swift 2        Features/Vehicle/Vehicle3DSheet.swift 1
Features/Vehicle/VehicleView.swift 8
```

26 处闭包的第一个参数原本都写成 `_`（旧值未被使用），所以降级只是去掉一个占位参数，逻辑零变化。

---

## 2. 四件套

### MODIFIED

```
project.yml                                        （2 行：部署目标 17.0 → 16.7）
JiheDrive/App/MainTabView.swift                    （1 行删 + 1 行加 + 1 行 onChange 签名）
JiheDrive/App/RootView.swift                       （3 行 onChange 签名）
JiheDrive/Core/Design/AppleUI.swift                （3 行 onChange 签名）
JiheDrive/Core/Design/PowerButton.swift            （1 行 symbolEffect → 兼容方法）
JiheDrive/Core/Design/iOS16Compat.swift            （新增文件）
JiheDrive/Features/Mirror/MirrorView.swift         （2 行 onChange 签名）
JiheDrive/Features/Settings/SettingsView.swift     （1 行 onChange 签名）
JiheDrive/Features/Vehicle/BatterySheet.swift      （1 行 onChange 签名）
JiheDrive/Features/Vehicle/DashboardWallpaperSheet.swift （1 行）
JiheDrive/Features/Vehicle/HeroStage.swift         （2 行）
JiheDrive/Features/Vehicle/ThemeSheet.swift        （2 行）
JiheDrive/Features/Vehicle/Vehicle3DSheet.swift    （1 行）
JiheDrive/Features/Vehicle/VehicleView.swift       （8 行 onChange + 1 行 symbolEffect）
JiheDriveWidget/JiheDriveWidget.swift              （1 行 containerBackground + 1 行删除）
JiheDriveWidget/WidgetCompat16.swift               （新增文件）
.github/workflows/ios-unsigned.yml                 （产物改名 + 最低版本校验步骤）
build-ipa.sh                                       （新增，macOS 一键打包）
README.md                                          （最低系统说明）
```

### DIFF（关键行）

```diff
-    iOS: "17.0"
+    iOS: "16.7"
-    IPHONEOS_DEPLOYMENT_TARGET: "17.0"
+    IPHONEOS_DEPLOYMENT_TARGET: "16.7"

- .onChange(of: model.isLoggedIn) { _, loggedIn in
+ .onChange(of: model.isLoggedIn) { loggedIn in
  （其余 24 处同型：删掉第一个 `_` 参数）

- .sensoryFeedback(.selection, trigger: tab)
+ （删除，改由 onChange(of: tab) 内调用 Haptics.selection()）

- .contentTransition(.symbolEffect(.replace))
+ .symbolReplaceTransition()

- .containerBackground(for: .widget) { widgetBackground }
+ .widgetContainerBackgroundCompat { widgetBackground }

- .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
- .contentMarginsDisabled()
+ .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
```

### VERIFICATION

```bash
# 0) 静态复检：不应再有 iOS 17 专属符号（iOS16Compat/WidgetCompat16 内部除外）
grep -rn "sensoryFeedback\|symbolEffect\|containerBackground\|contentMarginsDisabled" \
  JiheDrive JiheDriveWidget JiheDriveMirror --include="*.swift"

# 1) 部署目标
grep -n "16.7" project.yml

# 2) 生成工程 + 未签名编译（macOS）
xcodegen generate
xcodebuild -project JiheDrive.xcodeproj -scheme JiheDrive -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

# 3) 产物最低系统必须为 16.7
/usr/libexec/PlistBuddy -c "Print :MinimumOSVersion" \
  build/Build/Products/Release-iphoneos/JiheDrive.app/Info.plist
# 期望输出：16.7
```

### ROLLBACK

```bash
# 解压留存的原版源码覆盖回来即可
# 或按上表逐条反向替换；
# 最省事：把 jihe-drive-ios-main（原始 iOS 17 版）整目录覆盖回项目
```

---

## 3. 打包成 IPA

iOS 应用只能在 **macOS + Xcode** 上编译，Windows 做不到（没有 `xcodebuild`、没有 iOS SDK）。本机是 Windows，所以这一步要在下面两条路里选一条，路径都已备好。

### 路线 A：GitHub Actions（推荐，零配置）

1. 把本目录推到你的仓库（`main` 分支）。
2. 打开 `Actions` → `Unsigned IPA` → 自动/手动 `Run workflow`。
3. 跑完在 Artifacts 下载 `JiheDrive-16.7-unsigned`，里面就是 `JiheDrive-16.7-unsigned.ipa`（结构 `Payload/JiheDrive.app`）。
4. 日志里会打印 `MinimumOSVersion`，必须是 `16.7`。

### 路线 B：本机 / 任意 Mac 一条命令

```bash
brew install xcodegen      # 只装一次
./build-ipa.sh             # 产出 JiheDrive-16.7-unsigned.ipa
```

脚本等价于：`xcodegen generate` → `xcodebuild ... CODE_SIGNING_ALLOWED=NO` → 组装 `Payload/` → `zip`。

---

## 4. 装到 iOS 16.7.2 手机

1. Windows 装 **Sideloadly**（或 Mac 用 AltStore / Xcode 直接跑）。
2. 手机 → 设置 → 隐私与安全性 → **开发者模式** 打开并重启（iOS 16 起侧载必须）。
3. Sideloadly 里拖入 `JiheDrive-16.7-unsigned.ipa`，填 Apple ID，开始签名安装。
4. 装完到 设置 → 通用 → VPN与设备管理 信任该开发者证书。
5. 免费证书 **7 天** 到期，重签即可（App 数据在重签同 bundle id 时可保留）。

注意两点（跟 iOS 版本无关，跟签名账号有关）：

- **App Groups / Keychain access group** 需要付费开发者账号。免费账号侧载时这两个 entitlement 会失效：
  - 小组件、投屏扩展与主 App 的数据共享（`group.com.liruixin.jihedrive`）会拿不到数据；
  - 主 App 的 token 走 `KeychainStore`，它自带「无 access group」回退路径，登录态仍能存；
  - 投屏（CarPlay 镜像 / ReplayKit）依赖扩展通信，免费证书下大概率不可用。
- 想要小组件和投屏正常，得用付费账号（或 TrollStore/越狱环境装未签名包）。

---

## 5. 未验证项（NOT RUN）

本环境是 Windows，没有 Xcode，**编译与 IPA 产物均未实际执行**，因此下列项标记为未验证：

| 项 | 状态 | 复现命令 |
|---|---|---|
| `xcodebuild` 编译通过 | NOT RUN | `xcodegen generate && xcodebuild -project JiheDrive.xcodeproj -scheme JiheDrive -destination 'generic/platform=iOS' build` |
| IPA 产物生成 | NOT RUN | `./build-ipa.sh` |
| 16.7.2 真机启动 | NOT RUN | Sideloadly 安装后打开 App |
| 投屏/小组件在 16.7 的表现 | NOT RUN | 真机点「投屏」页 + 添加桌面小组件 |

如果编译报错，把 `build.log` 里第一段 `error:` 发我，按错误点继续收敛（常见是某个 SF Symbol 名或个别 SwiftUI 重载在 16 SDK 上签名不同）。


---

## 7. 云端构建结果（GitHub Actions 实际跑出来的补丁）

源码降级后本机没有 Xcode，因此把工程推到 GitHub 私有仓库用 macOS runner 无签名编译。真机部署目标一改，编译器才暴露出上游隐藏的 iOS 17 依赖，共 3 类，均已修：

| # | 位置 | 现象（CI 报错） | 处理 |
|---|---|---|---|
| 7 | `Core/CarPlayMirror/CPVideoTranscoder.swift`（`makeSession` / `decode`） | `kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder`、`VTDecompressionSessionCreate`、`VTDecompressionSessionDecodeFrame` 均 `only available in iOS 17.0 or newer`（广播扩展里更严：`application extensions for iOS 17.0`） | 两处入口统一加 `guard #available(iOS 17.0, *) else { … }`（后来改用 C 接口桥接恢复，见第 8 节） |
| 8 | `JiheDriveWidget/JiheDriveWidget.swift:462`（`controlButton`） | `Button(intent:label:)` `only available in application extensions for iOS 17.0 or newer` | 拆成 `controlGlyph`（纯图标）+ `if #available(iOS 17.0, *)` 分支：17 用交互按钮，16 只显示状态图标（16 的 WidgetKit 本身不支持交互按钮） |
| 9 | `Features/Vehicle/MessageInboxView.swift:333/335/337/365`、`ThemeSheet.swift:288` | `Text.foregroundStyle(_:)` / 双参数 `foregroundStyle(_:_:)` `only available in iOS 17.0 or newer` | 改为 `Text.foregroundColor(_:)`（`View` 上的单参数 `foregroundStyle` 是 15+，不动） |

> 说明：`project.yml` 里给广播扩展保留的 `SWIFT_ACTIVE_COMPILATION_CONDITIONS: MIRROR_EXTENSION` 仅作标记用途；第 7 项最终改成两个 target 通用的运行时可用性判断，避免"扩展能编、App 编不过"的分叉。

### 最终产物

| 项 | 值 |
|---|---|
| 文件 | `JiheDrive-16.7-unsigned.ipa` |
| 大小 | 4,059,731 字节（≈3.9 MB） |
| SHA-256 | `39391081A15DDB6956605D4D96422B9AA410ADDFDE46F735DDBCFF1578021E37` |
| 架构 | arm64（真机） |
| MinimumOSVersion | App / Widget / Mirror 三个 target 均为 `16.7` |
| 签名状态 | 无 `_CodeSignature`、无 `embedded.mobileprovision`（未签名，需自签后安装） |
| 构建环境 | GitHub Actions `macos-15` + XcodeGen + `xcodebuild -destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO` |
| 工作流 | https://github.com/l85162262-lab/jihe-drive-ios-16/actions/workflows/build-ipa.yml |
| 成功运行 | https://github.com/l85162262-lab/jihe-drive-ios-16/actions/runs/45166141667 （Run #11，2m28s） |

### 安装（自签）

1. 电脑装 Sideloadly，iPhone 用数据线连上；
2. 把 `JiheDrive-16.7-unsigned.ipa` 拖进去，Apple ID 填免费账号；
3. 首次安装后到「设置 → 通用 → VPN 与设备管理」信任描述文件；
4. 免费证书 7 天到期，需重新自签一次（Sideloadly 会保留 App 数据）。

> 注意：免费个人证书不支持 App Groups 与 keychain-access-groups。装完后「小组件」「极核投屏」因无法跨进程共享数据会拿不到车况，App 主功能正常；要完整能力需付费开发者账号（`group.com.liruixin.jihedrive` 需在开发者后台注册）。


---

## 8. 补丁二：把「同机镜像」在 iOS 16 上救回来（C 接口桥接）

第 7 项最初是「iOS 16 直接降级、投屏解码不可用」。后续定位到真正原因：**限制的是 Swift 封装，不是 VideoToolbox 本身**。

- `kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder` / `RequireHardwareAccelerated…`：Swift 里标成 iOS 17（扩展里更严），但 C 头文件里是 iOS 8 起就有；
- `VTDecompressionSessionDecodeFrame(_:sampleBuffer:flags:infoFlagsOut:)`：Swift 只暴露 iOS 17 的 `outputHandler:` 版本，老的 C 版（带 `sourceFrameRefCon`）在 Swift 里根本看不到；
- `VTDecompressionSessionCreate` 本身在 iOS 16 上是可用的（Run #9 的报错里只有规格常量一条）。

因此改成：

| 文件 | 改动 |
|---|---|
| `JiheDrive/Core/CarPlayMirror/CPVTShim.h` `.c`（新增） | C 函数 `CPVTDecodeFrame(session, sampleBuffer)`，内部 `VTDecompressionSessionDecodeFrame` + `kVTDecodeFrame_EnableAsynchronousDecompression` |
| `JiheDrive/Core/CarPlayMirror/JiheDrive-Bridging-Header.h`（新增） | 把上面头文件暴露给 Swift |
| `project.yml` | App 与 Mirror 两个 target 都加 `SWIFT_OBJC_BRIDGING_HEADER`；Mirror 的 sources 增加 `CPVTShim.c` |
| `CPVideoTranscoder.swift` | `decoderSpecification` 传 `nil`（交回系统自动选硬/软解）；`decode` 改调 `CPVTDecodeFrame`；创建会话仍走 `VTDecompressionSessionCreate` + C 回调记录（`cpvtDecodeOutputCallback`） |

验证：Run #10 构建的 IPA 里，`JiheDrive` 与 `JiheDriveMirror` 两个 Mach-O 均含 `CPVTDecodeFrame` 符号，且不再引用 `RequireHardwareAcceleratedVideoDecoder`。

> 仍未验证的是**运行时**：iOS 16 真机上 `VTDecompressionSessionCreate` 会不会因扩展限制被系统拒绝。若被拒，`MirrorLogStore` 会记「创建解码会话失败（…）」，App 不会崩。整屏广播扩展（ReplayKit）与同机 CarPlay 镜像共用这套解码，两者会同时生效或同时写失败日志。


---

## 9. 补丁三：投屏自检的「Wi-Fi 连接」误判

现象：明明连上了仪表热点，自检第二项仍报「未检测到 Wi-Fi」，其余三项（配件身份 / 本机地址 / 仪表可达）都通过，而且这项是阻断项，会卡住「开始投屏」。

原因：该项原来只看 `MirrorStore.currentSSIDSnapshot()` 能不能读到 **SSID**。读取 SSID 需要两样东西——`com.apple.developer.networking.wifi-info` 权限（`Access WiFi Info`）和定位权限；免费个人证书无法声明这个 entitlement，所以 SSID 恒为 `nil`，跟有没有连 Wi-Fi 无关。

改法（`CPMirrorDiagnostics.checkWiFi`）：

1. 能读到 SSID → 照旧显示「已连接 xxx」；
2. 读不到 SSID → 退回判 `localIPv4()` 是否有 en0 且非 `169.254.*` 的地址（连上热点必有 DHCP 地址），通过并注明「当前安装包读不到 SSID（需 Access WiFi Info 权限，免费证书不提供），改用本机地址判断」；
3. 两者都不成立才判失败，提示仍指向定位权限。

验证：Run #11 产出的 `JiheDrive` 二进制里已含新文案「当前安装包读不到 SSID」，版本 16.7 / 未签名不变。