# ZYNPJ 极核智行 2.1.27（build 34）— CarPlay iAP2 会话恢复重做

构建：CI run `47880301284`（`build-zyjpj.yml` @ `perf/2.1.9-power`，commit `2d2c413`），
IPA 16,771,289 B，SHA-256 `5B6D88DE69F8655CE4CF164B6C6DA483A795CC34C6460E1FF3A26F22183DC8CD`。

按《你上传的方案》第 1~4 节改造 `JiheDrive/ZYNPGMirror/SameDeviceProbe.swift`：
不再把「CarPlay 连不上」当成 VideoToolbox 问题处理，先把 iAP2 / CarPlay 会话的**跨启动恢复链路**修好。
VideoToolbox 的 `-12903` 本轮不动，等这份恢复逻辑实车验证通过后单独处理。

## 一、修掉的两个真实逻辑漏洞

1. **异常恢复的第一轮没有换 DeviceID**
   - 旧代码：`rotatedDeviceID(base, attempt: attemptIndex)`，`attemptIndex = 0` 时原样返回配置里的 DeviceID。
     配件名称换了，端点标识没换；如果 iOS 的 CarPlay 会话缓存正好绑在原 DeviceID 上，第一次恢复等于白跑。
   - 新代码：只要台账显示上次会话没收干净，`rotationBase = deviceSeed + 1`，
     第一轮就是 `#1` 身份，`rotation > 0` 时对 MAC 尾字节做 `^1/^2/^3`，保证与原值一定不同。

2. **没收到 0x4304 就把异常标记清了**
   - 旧代码：`if markClean, linked || requested { sessionWasLive = false }` 在发出 0x4303 之前就清标记，
     随后又打印「未收到 0x4304，链路已发出停止请求」——系统没确认，程序却当成正常收尾。
   - 新代码：`CarPlayRecoveryLedger` 三态记录
     （`markStopRequested` → `markStopAcked` / `markStopUnacked`），
     **只有真正收到 0x4304 才把 `wasLive` 清成 false**；超时一律保留脏标记，下次启动先清场。

## 二、跨启动的多轮恢复台账（`CarPlayRecoveryLedger`）

UserDefaults 键前缀 `carplay.recovery.`，字段：

| 字段 | 含义 |
| --- | --- |
| `wasLive` | 会话开始过、但没拿到系统确认（App 被杀 / 车断电 / 热点消失） |
| `softStop` | 是我们主动发 0x4303 却没等到 0x4304（软异常：只换端点标识，不改配件名） |
| `stopAcked` | 最近一次收尾拿到了 0x4304 |
| `stopUnacked` | 停止请求发出但未确认，跨启动保留 |
| `round` | 连续失败轮次，跨启动累加；控制连接一建立就归零 |
| `deviceSeed` | 下一轮该用第几个配件身份；失败一次 +1，成功归零 |
| `lastStage` | 上次停在哪一步（进日志与恢复提示） |

- 旧版单布尔键 `carPlaySessionWasLive` 会自动迁移成新台账（为真即视为一次异常收尾、`deviceSeed = 1`）。
- 台账在日志里以一行中文摘要输出：`上次会话未收尾 · 已连续 2 轮未成功 · 下一轮身份 #3 · 停在「控制连接超时…」`。
- RSA 身份证书与配对密钥**不动**，只轮换端点标识（硬异常才连配件名一起换，例如 `ZYNPG_JH R3`）。

## 三、单次启动内的 4 轮重建（原为 2 轮）

| 轮次 | 地址 | 等 0x4304 | 等控制连接 | 补发 0x4303 |
| --- | --- | --- | --- | --- |
| 1 | 本机回环 `127.0.0.1` | 3.0 s | 12 s | 否 |
| 2 | 车机局域网地址 | 4.0 s | 12 s | 是 |
| 3 | 本机回环 | 5.0 s | 15 s | 是 |
| 4 | 车机局域网地址 | 6.0 s | 15 s | 是 |

- 每轮重建前：`transport.onData = nil` → `transport.stop()` → 清空 `parser / messageBytes / sequence / acknowledgement / session / lastPayloadSequence`，
  并清 `stopToken / stopAckHandler / teardownToken`，避免上一轮的回调污染新会话。
- 每轮超时都会先发 0x4303 清场再重建；第 2 轮起补发一次 0x4303（有些系统第一次不回应）。
- 4 轮全部失败：**不再把台账清成干净**，而是 `round += 1`、`deviceSeed += 1` 留给下次启动继续，日志给出可执行的下一步。

## 四、控制连接超时诊断

新增 `diagnosticText()`，超时日志变成一行可直接定位的信息：

```
CarPlay 控制连接超时诊断（第 2/4 轮 · 身份 #2）：阶段=已请求在 127.0.0.1:7000 启动 CarPlay（身份 #1）…
链路=已连接 · 认证=完成 · 识别=完成 · 0x4301=已发 · 地址=127.0.0.1:7000 · 控制连接=未建立
· 最近收=0x4300 · 最近发=0x4301 · RTSP 监听器=就绪(端口 7000) · 控制连接=0 · 会话=0 · 媒体链路=无
```

- `NativeReceiver` 新增 `listenerSnapshot()`，把 `NWListener` 的 `ready / waiting / failed / cancelled` 状态留成文本快照，
  这样能区分「iAP2 没认证过去」和「iAP2 通了、iOS 根本没来拨 7000」。
- 若 `identified == false`，额外打印一条：这不是 CarPlay 会话缓存问题，先查配件认证/识别。
- 20 s 启动超时也会带同一份诊断。

## 五、行为变化（实车验证时注意看这几行）

1. 上次异常收尾后启动：`本轮从第 N 轮恢复开始：首个身份 #K，配件名称同步更换 / 只换端点标识…`
2. 正常收尾且拿到确认：`系统已确认 CarPlay 会话结束，恢复台账已清零`
3. 收尾没确认：`未收到 0x4304：…台账保留异常标记，下次启动先清场再连`
4. 第 2/3/4 轮：`CarPlay 控制连接超时，正在清场并重建会话（第 2/4 次 · 身份 #2 · 车机局域网）…`
5. 控制连接建立：`CarPlay 控制连接已建立（身份 #2 · 第 2/4 轮），恢复台账已归零`

本轮**最长**会在 4 轮后用约 70 秒判定失败（旧版 2 轮约 30 秒）；每次失败都会把轮次带给下一次启动，不会重置成 0。

## 六、验证

```bash
python3 check-2.1.27.py ZYNPJ-Jihe-v2-unsigned.ipa
```

本包实测 **RESULT PASS**（22 项）。注意 release 构建会把 `markStopAcked / markStopUnacked /
rotatedDeviceID / rotatedName / markHealthy` 这类 private static 小函数内联掉，符号表里是 0，
所以校验口径改成「符号 + 新代码独有的长中文串」：

- 符号：`CarPlayRecoveryLedger` 22、`diagnosticProvider` 3、`listenerSnapshot` 2、
  `handleControlTimeout` 3、`diagnosticText` 1、`controlStageText` 1、`deviceSeed` 2、`softStop` 2、`stopUnacked` 2
- 文案：`上次 CarPlay 会话没有收干净`、`系统确认会话结束（0x4304）`、
  `0x4303 已发出但未收到 0x4304`、`台账保留异常标记`、`CarPlay 控制连接超时诊断`、
  `控制连接超时（iAP2 链路未建立）`、`本轮 CarPlay 媒体走本机回环`、`个配件身份重建`、
  `轮，下次启动会自动接着恢复`、`第一轮没等到 0x4304，补发一次 0x4303` 各 1
- `carplay.recovery.` 8、`carPlaySessionWasLive` 1（迁移分支）

实车：拔车电/杀 App → 重新上车，日志应出现「上次会话未收尾…首个身份 #1」并最终出现「控制连接已建立…台账已归零」。

## 七、回滚

```bash
git revert <2.1.27 提交>
# 或回到 2.1.26 / build 33：
git checkout 09f62ad -- JiheDrive/ZYNPGMirror/SameDeviceProbe.swift
git checkout 09f62ad -- JiheDrive/ZYNPGMirror/NativeReceiver.swift
git checkout 09f62ad -- JiheDrive/ZYNPGMirror/ReceiverViewController.swift
git checkout 09f62ad -- JiheDrive/Info.plist
```
