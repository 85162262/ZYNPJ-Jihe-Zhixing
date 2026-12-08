import Foundation

/// 跨启动的 CarPlay 会话恢复台账（2.1.27）。
///
/// 旧版只有一个布尔值 `carPlaySessionWasLive`，而且是在发出 0x4303 之后、拿到 0x4304
/// 之前就把它清掉——系统并没有确认旧会话结束，App 却当成正常收尾，下一次启动就不会
/// 执行完整清场，CarPlay 会一直挂在旧端点上连不进来。
///
/// 这里换成一个可以跨启动延续的记录：
/// - `wasLive`：会话开始过，但没拿到系统确认（App 被杀、车断电、Wi-Fi 突然消失都算脏收尾）；
/// - `softStop`：是我们主动发的 0x4303 却没等到 0x4304，这种只轮换端点标识、不改配件名；
/// - `round`：连续失败的恢复轮次，跨启动累加，控制连接一建立就归零；
/// - `deviceSeed`：下一轮该用第几个配件身份，失败一次 +1，成功归零。
struct CarPlayRecoveryLedger {
    private static let prefix = "carplay.recovery."
    private static let legacyKey = "carPlaySessionWasLive"

    var wasLive: Bool
    var softStop: Bool
    var stopAcked: Bool
    var stopUnacked: Bool
    var round: Int
    var deviceSeed: Int
    var lastStage: String
    /// 2.1.29：上次真正拿来建端点的身份。iOS 的 CarPlay 会话缓存按端点标识记住一台「配件」，
    /// 会话没收干净时换新身份永远对不上那条旧记录，所以下一次启动先用它回去「接旧账」。
    var lastDeviceID: String
    var lastName: String
    var lastRotation: Int
    var updatedAt: Date?

    var summary: String {
        var parts: [String] = [wasLive ? "上次会话未收尾" : "上次会话已收尾"]
        if stopUnacked { parts.append("0x4303 未确认") }
        if round > 0 { parts.append("已连续 \(round) 轮未成功") }
        if deviceSeed > 0 { parts.append("下一轮身份 #\(deviceSeed)") }
        if !lastDeviceID.isEmpty { parts.append("上次端点 #\(lastRotation) \(lastDeviceID)") }
        if !lastStage.isEmpty { parts.append("停在「\(lastStage)」") }
        return parts.joined(separator: " · ")
    }

    static func load() -> CarPlayRecoveryLedger {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: prefix + "wasLive") == nil, defaults.object(forKey: legacyKey) != nil {
            // 从 2.1.26 及以前的单布尔台账迁移：老标记为真就当成一次异常收尾。
            let legacy = defaults.bool(forKey: legacyKey)
            defaults.removeObject(forKey: legacyKey)
            if legacy {
                let migrated = CarPlayRecoveryLedger(wasLive: true, softStop: false, stopAcked: false,
                                                    stopUnacked: false, round: 0, deviceSeed: 1,
                                                    lastStage: "旧版单布尔台账迁移",
                                                    lastDeviceID: "", lastName: "", lastRotation: 0,
                                                    updatedAt: Date())
                migrated.save()
                return migrated
            }
        }
        return CarPlayRecoveryLedger(
            wasLive: defaults.bool(forKey: prefix + "wasLive"),
            softStop: defaults.bool(forKey: prefix + "softStop"),
            stopAcked: defaults.bool(forKey: prefix + "stopAcked"),
            stopUnacked: defaults.bool(forKey: prefix + "stopUnacked"),
            round: defaults.integer(forKey: prefix + "round"),
            deviceSeed: defaults.integer(forKey: prefix + "deviceSeed"),
            lastStage: defaults.string(forKey: prefix + "lastStage") ?? "",
            lastDeviceID: defaults.string(forKey: prefix + "lastDeviceID") ?? "",
            lastName: defaults.string(forKey: prefix + "lastName") ?? "",
            lastRotation: defaults.integer(forKey: prefix + "lastRotation"),
            updatedAt: defaults.object(forKey: prefix + "updatedAt") as? Date)
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(wasLive, forKey: Self.prefix + "wasLive")
        defaults.set(softStop, forKey: Self.prefix + "softStop")
        defaults.set(stopAcked, forKey: Self.prefix + "stopAcked")
        defaults.set(stopUnacked, forKey: Self.prefix + "stopUnacked")
        defaults.set(round, forKey: Self.prefix + "round")
        defaults.set(deviceSeed, forKey: Self.prefix + "deviceSeed")
        defaults.set(lastStage, forKey: Self.prefix + "lastStage")
        defaults.set(lastDeviceID, forKey: Self.prefix + "lastDeviceID")
        defaults.set(lastName, forKey: Self.prefix + "lastName")
        defaults.set(lastRotation, forKey: Self.prefix + "lastRotation")
        defaults.set(Date(), forKey: Self.prefix + "updatedAt")
    }

    /// 2.1.29：每次建端点前落盘。进程被杀、车断电之后，下一次启动才知道该用哪个标识回去接旧账。
    static func markAttached(deviceID: String, name: String, rotation: Int) {
        var ledger = load()
        ledger.lastDeviceID = deviceID
        ledger.lastName = name
        ledger.lastRotation = rotation
        ledger.save()
    }

    /// 控制连接真的建立：这一轮算成功，累计轮次与身份序号一起归零。
    static func markHealthy() {
        var ledger = load()
        ledger.wasLive = true
        ledger.softStop = false
        ledger.stopAcked = false
        ledger.stopUnacked = false
        ledger.round = 0
        ledger.deviceSeed = 0
        ledger.lastStage = "CarPlay 控制连接已建立"
        ledger.save()
    }

    /// 发出 0x4303 之前先落盘：从这一刻起就算「未确认」，只有 0x4304 才能改写它。
    static func markStopRequested() {
        var ledger = load()
        ledger.softStop = true
        ledger.stopUnacked = true
        ledger.stopAcked = false
        ledger.lastStage = "已发 0x4303，等待 0x4304"
        ledger.save()
    }

    /// 系统回 0x4304：唯一可以清异常标记的路径。
    static func markStopAcked() {
        var ledger = load()
        ledger.wasLive = false
        ledger.softStop = false
        ledger.stopAcked = true
        ledger.stopUnacked = false
        ledger.round = 0
        ledger.deviceSeed = 0
        // 旧端点的会话已经被系统确认结束，下一次启动不必再拿它回去「接旧账」。
        ledger.lastDeviceID = ""
        ledger.lastName = ""
        ledger.lastRotation = 0
        ledger.lastStage = "系统确认会话结束（0x4304）"
        ledger.save()
    }

    /// 发了停止请求但没等到确认：保留脏标记，下次启动先清场再连。
    static func markStopUnacked() {
        var ledger = load()
        ledger.wasLive = true
        ledger.softStop = true
        ledger.stopAcked = false
        ledger.stopUnacked = true
        ledger.lastStage = "0x4303 已发出但未收到 0x4304"
        ledger.save()
    }

    /// 一轮恢复彻底失败：轮次 +1、身份序号 +1，脏标记继续留着给下一次启动用。
    static func markFailure(stage: String) {
        var ledger = load()
        ledger.wasLive = true
        ledger.softStop = false
        ledger.stopAcked = false
        ledger.round += 1
        ledger.deviceSeed += 1
        ledger.lastStage = String(stage.prefix(120))
        ledger.save()
    }
}

/// Background-queue session for the direct accessory transport so CoreAccessories XPC never blocks the main thread.
final class SameDeviceProbe: @unchecked Sendable {
    enum Step: Int, Equatable, Sendable {
        case idle = 0
        case linking = 1
        case authenticated = 2
        case identified = 3
        case requestingCarPlay = 4
        case controlConnected = 5
    }

    /// 单次启动内最多重建几轮。方案要求「不局限于一两次尝试」：
    /// 4 轮身份交替本机回环 / 局域网地址，跨启动再由台账接着累加。
    private let maxAttempts = 4

    /// 每一轮的差异点：地址、等 0x4304 的时长、等控制连接的时长、是否补发 0x4303。
    private struct AttemptPlan {
        let useLoopback: Bool
        let stopTimeout: TimeInterval
        let controlTimeout: TimeInterval
        let repeatsStop: Bool
    }

    private let queue = DispatchQueue(label: "local.zynpg.jh.samedevice", qos: .userInitiated)
    private let transport = DirectAccessoryTransport()
    private var parser = IAP2Parser()
    private var generation = UUID()
    private var active = false
    private var linked = false
    private var authenticated = false
    private var identified = false
    private var sequence: UInt8 = 0x10
    private var acknowledgement: UInt8 = 0
    private var lastPayloadSequence: UInt8?
    private var session: UInt8 = 1
    private var identity: AccessoryIdentity?
    private var configuration: ReceiverConfiguration?
    private var messageBytes = Data()
    private var requested = false
    private var controlConnected = false
    private var expectsLocalControl = true

    /// 本轮使用的配件身份序号（0 = 原始身份）。每次重建 +1，iOS 的 CarPlay 会话缓存
    /// 是按配件端点缓存的，换标识等于换一台「新配件」。
    private var identityRotation = 0
    /// 本次启动第一个身份序号：正常启动从 0 起，异常收尾从台账的 deviceSeed + 1 起。
    private var rotationBase = 0
    /// 台账里累计的连续失败轮次，只用于日志。
    private var recoveryRound = 0
    private var recoveringFromAbnormalEnd = false
    /// 是否连配件名称一起换：只有「进程被杀/断电」这种硬异常才改名，
    /// 主动停止没等到 0x4304 的软异常只换端点标识，避免 CarPlay 设备名来回跳。
    private var rotatesName = false
    private var baseDeviceID = ""
    private var activeDeviceID = ""
    private var baseName = ""
    private var activeName = ""
    private var lastAddressText = ""
    private var lastStageText = ""
    private var lastReceivedID = ""
    private var lastSentID = ""
    private var lastControlTimeout: TimeInterval = 12

    /// 0x4303 的等待挂起点：收到 0x4304 提前回调，超时按未确认处理。
    private var stopToken: UUID?
    private var stopAckHandler: (() -> Void)?
    private var teardownToken: UUID?

    var onLog: ((String) -> Void)?
    var onFinished: ((String) -> Void)?
    var onStage: ((String) -> Void)?
    var onStep: ((Step) -> Void)?

    /// 超时诊断用：上层（ReceiverViewController）回传 RTSP 监听器与控制连接的真实状态，
    /// 用来区分「iAP2 没认证过去」和「iAP2 好了但监听器/控制连接没起来」。
    var diagnosticProvider: (() -> String)?

    /// 2.1.28：方案第 5 步——重建 iAP2 之前，先让上层确认 RTSP 控制监听还在；
    /// 已经挂掉就就地重建，回调带回可用端口（nil = 没有监听器，按原端口继续）。
    var onRefreshListener: ((@escaping (UInt16?) -> Void) -> Void)?

    /// 2.1.29：监听器自连测试。从本进程连一次 127.0.0.1:端口，成功说明监听器真的在 accept，
    /// 「iOS 不拨号」这件事就只能记在系统头上，不用再怀疑自己的 RTSP。
    var onSelfProbe: ((@escaping (Bool) -> Void) -> Void)?

    /// 上次会话真正用过的端点身份：会话没收干净时，第 1 轮先拿它回去接旧账。
    private var reuseDeviceID = ""
    private var reuseName = ""
    private var reuseRotation = 0
    private var reusingPreviousIdentity = false
    /// 0x4301 发出后既没有 0x4302 也没有控制连接，连续几次算「系统没受理」。
    private var silentStarts = 0
    private var lastSelfProbeOK: Bool?
    /// 0x4300 可能重复到达：只允许处理一次，免得旧账清两遍、0x4301 发两轮。
    private var carPlayRequestStarted = false

    deinit { transport.stop() }

    func start(configuration: ReceiverConfiguration, identity: AccessoryIdentity, expectsLocalControl: Bool = true) {
        queue.async { [weak self] in
            self?.startOnQueue(configuration: configuration, identity: identity, expectsLocalControl: expectsLocalControl)
        }
    }

    func stop(markClean: Bool = true) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.active, self.linked || self.requested || self.controlConnected else {
                self.stopOnQueue()
                return
            }
            // 2.1.27：不再在等 0x4304 之前清异常标记。
            // 先把「已请求结束、未确认」落盘，系统回 0x4304 才清；不回就保留脏标记。
            CarPlayRecoveryLedger.markStopRequested()
            self.log(markClean
                ? "正在结束 CarPlay 会话，等待系统确认（0x4304）…"
                : "被动收尾（链路异常/切网重连）：先按未确认处理，等系统 0x4304 再清台账…")
            self.requestSessionStop(timeout: 3.5, repeats: true) { [weak self] acked in
                guard let self else { return }
                if acked {
                    CarPlayRecoveryLedger.markStopAcked()
                    self.log("系统已确认 CarPlay 会话结束，恢复台账已清零")
                } else {
                    CarPlayRecoveryLedger.markStopUnacked()
                    self.log("未收到 0x4304：链路已发出停止请求，但系统没有确认结束。台账保留异常标记，下次启动先清场再连")
                }
                self.stopOnQueue()
            }
        }
    }

    func didConnectControl() {
        queue.async { [weak self] in
            guard let self, self.active else { return }
            // 2.1.32：清场已经开始时接管这一条没有意义（0x4303 都发出去了），
            // 只写日志，不要谎报「台账已归零」。
            if self.teardownToken != nil {
                self.log("控制连接在清场过程中到达（身份 #\(self.identityRotation)）：本轮已作废，继续重建")
                return
            }
            self.controlConnected = true
            self.recoveringFromAbnormalEnd = false
            CarPlayRecoveryLedger.markHealthy()
            self.stage("CarPlay 控制连接已建立（身份 #\(self.identityRotation) · 第 \(self.attemptIndex + 1)/\(self.maxAttempts) 轮），恢复台账已归零",
                step: .controlConnected)
        }
    }

    private var attemptIndex = 0

    private func startOnQueue(configuration: ReceiverConfiguration, identity: AccessoryIdentity, expectsLocalControl: Bool) {
        stopOnQueue()
        active = true
        self.identity = identity
        self.configuration = configuration
        self.expectsLocalControl = expectsLocalControl
        self.baseDeviceID = configuration.deviceID
        self.baseName = configuration.name
        self.attemptIndex = 0

        let ledger = CarPlayRecoveryLedger.load()
        recoveryRound = ledger.round
        recoveringFromAbnormalEnd = ledger.wasLive
        rotatesName = ledger.wasLive && !ledger.softStop
        // 关键修复：异常恢复的第一轮就必须换身份。旧版 attemptIndex=0 时返回原 DeviceID，
        // 如果 iOS 把卡死的会话按原端点缓存，第一次恢复等于白跑。
        rotationBase = recoveringFromAbnormalEnd ? max(ledger.deviceSeed, 0) + 1 : 0
        reuseDeviceID = recoveringFromAbnormalEnd ? ledger.lastDeviceID : ""
        reuseName = ledger.lastName
        reuseRotation = ledger.lastRotation
        silentStarts = 0
        lastSelfProbeOK = nil

        if recoveringFromAbnormalEnd {
            log("上次 CarPlay 会话没有收干净（\(ledger.summary)），本轮从第 \(recoveryRound + 1) 轮恢复开始：首个身份 #\(rotationBase)，\(rotatesName ? "配件名称同步更换" : "只换端点标识、保留原配件名；RSA 身份与配对密钥不动")")
            if !reuseDeviceID.isEmpty {
                log("2.1.29 接旧账：第 1 轮先用上次那个端点（#\(reuseRotation) · \(reuseDeviceID)）向系统确认旧会话还在不在，0x4304 回来才算收干净")
            }
        }
        beginAttempt()
    }

    /// 建立一次本机配件端点并跑完整条 iAP2 握手。重建时整段状态清零，避免旧回调污染新会话。
    private func beginAttempt() {
        guard active, let configuration, let identity else { return }
        let run = UUID()
        generation = run
        transport.onData = nil
        transport.stop()
        parser = IAP2Parser()
        messageBytes = Data()
        sequence = 0x10; acknowledgement = 0; session = 1
        lastPayloadSequence = nil
        linked = false; authenticated = false; identified = false
        requested = false; controlConnected = false
        carPlayRequestStarted = false
        stopToken = nil; stopAckHandler = nil; teardownToken = nil
        lastAddressText = ""; lastReceivedID = ""; lastSentID = ""
        reusingPreviousIdentity = false
        if attemptIndex == 0, !reuseDeviceID.isEmpty {
            // 第 1 轮不换身份，而是回到上次真正建立过会话的那个端点：iOS 的会话缓存按端点记，
            // 只有同一个端点去问 0x4303，系统才可能认账并回 0x4304。
            reusingPreviousIdentity = true
            identityRotation = reuseRotation
            activeDeviceID = reuseDeviceID
            activeName = reuseName.isEmpty ? baseName : reuseName
            log("第 1 轮沿用上次端点（身份 #\(identityRotation) · \(activeDeviceID)）：先确认旧会话是否还挂在系统里，再发起 CarPlay")
        } else {
            identityRotation = rotationBase + attemptIndex
            activeDeviceID = Self.rotatedDeviceID(baseDeviceID, rotation: identityRotation)
            activeName = Self.rotatedName(baseName, rotation: identityRotation, visible: rotatesName)
        }
        CarPlayRecoveryLedger.markAttached(deviceID: activeDeviceID, name: activeName, rotation: identityRotation)
        let plan = attemptPlan(attemptIndex)
        lastControlTimeout = plan.controlTimeout

        transport.onData = { [weak self] data in
            self?.queue.async {
                self?.receive(data)
            }
        }
        do {
            // Use transport type 2 for a Wi-Fi accessory connection.
            try transport.start(withIdentifier: activeDeviceID, transportType: 2)
            stage("已创建本机配件端点（传输类型 2，第 \(attemptIndex + 1)/\(maxAttempts) 次 · 身份 #\(identityRotation) · \(activeDeviceID)），正在建立 iAP2", step: .linking)
            try transport.send(IAP2Packet.presence)
            queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, self.active, self.generation == run else { return }
                do {
                    let syn = IAP2Packet(control: 0x80, sequence: self.sequence, acknowledgement: 0, session: 0,
                        payload: Data([1, 5, 8, 0, 7, 0xd0, 0, 0xfa, 3, 3, 1, 0, 1]))
                    try self.transport.send(syn.encoded())
                } catch { self.finish("本机传输写入失败：\(error.localizedDescription)") }
            }
            queue.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self, self.active, self.generation == run, !self.requested else { return }
                self.finish("会话启动超时（链路=\(self.linked)，认证=\(self.authenticated)，识别=\(self.identified)）：\(self.diagnosticText())",
                    stage: "会话启动超时（链路=\(self.linked)，认证=\(self.authenticated)，识别=\(self.identified)）")
            }
            // 2.1.32：控制连接倒计时挪到 0x4301 真正发出时再起（见 startCarPlayRequests）。
            // 原来从建端点那一刻起算，接旧账要先花 2.5 s 等 0x4304，等于平白吃掉 1/5 的耐心。
        } catch { finish("本机传输失败：\(error.localizedDescription)") }
    }

    private func attemptPlan(_ index: Int) -> AttemptPlan {
        switch index {
        case 0:
            // 2.1.32：第 1 轮给足 16 s。刚切进车机 Wi-Fi 时 iOS 拨回来实测要 9 s，
            // 原来 12 s 还从建端点起算，真正留给系统的时间只剩 9 s，正好卡在门口。
            return AttemptPlan(useLoopback: true, stopTimeout: 3.0, controlTimeout: 16, repeatsStop: false)
        case 1:
            return AttemptPlan(useLoopback: false, stopTimeout: 4.0, controlTimeout: 15, repeatsStop: true)
        case 2:
            return AttemptPlan(useLoopback: true, stopTimeout: 5.0, controlTimeout: 15, repeatsStop: true)
        default:
            return AttemptPlan(useLoopback: false, stopTimeout: 6.0, controlTimeout: 15, repeatsStop: true)
        }
    }

    /// 控制连接迟迟不来：先诊断停在哪一层，再清场（等 0x4304）并换身份重建。
    private func handleControlTimeout(_ run: UUID) {
        guard active, generation == run, expectsLocalControl, !controlConnected else { return }
        let stageText = controlStageText()
        log("CarPlay 控制连接超时诊断（第 \(attemptIndex + 1)/\(maxAttempts) 轮 · 身份 #\(identityRotation)）：\(diagnosticText())")
        if attemptIndex == 0, let probe = onSelfProbe {
            probe { [weak self] ok in
                guard let self else { return }
                self.queue.async {
                    self.lastSelfProbeOK = ok
                    self.log(ok
                        ? "监听器自连测试成功（127.0.0.1）：RTSP 监听器确实在 accept，问题不在本机监听器"
                        : "监听器自连测试失败（127.0.0.1）：本机连自己的 7000 都连不上，先修监听器再谈 iOS")
                }
            }
        }
        if !identified {
            log("iAP2 停在认证/识别层（认证=\(authenticated)，识别=\(identified)）：这不是 CarPlay 会话缓存问题，先看配件认证是否被系统拒绝")
        }
        // 2.1.32：诊断完先留 0.8 s 观察窗再清场。10:25 那次 iOS 在超时后一秒才拨号回来，
        // 结果连接刚到就被自己发出的 0x4303 打断——明明能连上，被清场按灭了。
        queue.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.active, self.generation == run, self.expectsLocalControl else { return }
            if self.controlConnected {
                self.log("控制连接在清场前到达（身份 #\(self.identityRotation)）：取消本次重建，直接接上")
                return
            }
            self.teardownForRebuild(stage: stageText)
        }
    }

    /// 超时确认无误后才真正清场：发 0x4303、换身份、重建监听与 iAP2。
    private func teardownForRebuild(stage stageText: String) {
        guard attemptIndex + 1 < maxAttempts else {
            finish("已连续用 \(maxAttempts) 个配件身份重建（本机回环与局域网交替），iPhone 仍未建立 CarPlay 控制连接。诊断：\(diagnosticText())。这次失败已记成第 \(recoveryRound + 1) 轮，下次启动会自动接着恢复；也可以点「立即重新连接」立刻再跑一轮。若连续多轮仍不行，再考虑 launchctl reboot userspace（保留越狱）或重启 iPhone。",
                stage: stageText)
            return
        }
        attemptIndex += 1
        let plan = attemptPlan(attemptIndex)
        stage("CarPlay 控制连接超时，正在清场并重建会话（第 \(attemptIndex + 1)/\(maxAttempts) 次 · 身份 #\(rotationBase + attemptIndex) · \(plan.useLoopback ? "本机回环" : "局域网")）…")
        let token = UUID()
        teardownToken = token
        generation = token
        requestSessionStop(timeout: plan.stopTimeout, repeats: true) { [weak self] acked in
            guard let self, self.active, self.teardownToken == token else { return }
            self.log(acked ? "系统已确认旧会话结束" : "仍未收到 0x4304，按未确认处理")
            self.rebuildListener(token: token)
        }
    }

    /// 2.1.28：方案第 5 步——先确认 RTSP 控制监听还在，再重建 iAP2 会话。
    /// 监听器已经挂掉时上层会就地重新监听并回传新端口，0x4301 跟着换端口。
    private func rebuildListener(token: UUID) {
        guard let refresh = onRefreshListener else {
            beginAttemptAfterRebuild(token: token)
            return
        }
        refresh { [weak self] port in
            guard let self else { return }
            self.queue.async {
                guard self.active, self.teardownToken == token else { return }
                self.applyListenerPort(port)
                self.beginAttemptAfterRebuild(token: token)
            }
        }
        // 兜底：3 秒没回音就按原端口继续，别让重建卡死在监听器上。
        queue.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            guard let self, self.active, self.teardownToken == token else { return }
            self.log("RTSP 监听器重建没有回音，按原端口继续重建 iAP2")
            self.beginAttemptAfterRebuild(token: token)
        }
    }

    private func beginAttemptAfterRebuild(token: UUID) {
        guard active, teardownToken == token else { return }
        teardownToken = nil
        beginAttempt()
    }

    /// 监听器重建后端口可能变了，0x4301 必须用新端口。
    private func applyListenerPort(_ port: UInt16?) {
        guard let port, port != 0, var config = configuration else { return }
        if config.port != port {
            config.port = port
            self.configuration = config
            log("RTSP 监听器重建后端口变为 \(port)，后续 0x4301 改用新端口")
        }
    }

    /// 在现有 iAP2 链路上请求系统结束 CarPlay 会话，并等待 0x4304。
    /// 回调参数表示是否收到确认；链路没建立或发送失败会立刻回调 false。
    private func requestSessionStop(timeout: TimeInterval, repeats: Bool = false, completion: @escaping (Bool) -> Void) {
        guard active, linked || requested else {
            completion(false)
            return
        }
        guard (try? send(IAP2Message(id: 0x4303, parameters: []))) != nil else {
            completion(false)
            return
        }
        let token = UUID()
        stopToken = token
        stopAckHandler = { [weak self] in
            guard let self, self.stopToken == token else { return }
            self.stopToken = nil
            self.stopAckHandler = nil
            self.log("系统已确认 CarPlay 会话停止（0x4304）")
            completion(true)
        }
        if repeats {
            queue.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self, self.active, self.stopToken == token else { return }
                _ = try? self.send(IAP2Message(id: 0x4303, parameters: []))
                self.log("第一轮没等到 0x4304，补发一次 0x4303")
            }
        }
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, self.stopToken == token else { return }
            self.stopToken = nil
            self.stopAckHandler = nil
            completion(false)
        }
    }

    /// 每次重建换一个端点标识：CarPlay 的会话缓存是按配件来的，换标识等于换一台「新配件」。
    /// rotation > 0 时一定与原值不同（异或 1…3），rotation = 0 保持配置里的原身份。
    private static func rotatedDeviceID(_ base: String, rotation: Int) -> String {
        guard rotation > 0 else { return base }
        var parts = base.split(separator: ":").map(String.init)
        guard parts.count == 6, let tail = UInt8(parts[5], radix: 16) else {
            return "\(base)-R\(rotation)"
        }
        let delta = UInt8(((rotation - 1) % 3) + 1)
        parts[5] = String(format: "%02X", tail ^ delta)
        return parts.joined(separator: ":")
    }

    /// 只有硬异常（进程被杀 / 车断电）才连名称一起换；软异常只换端点标识。
    private static func rotatedName(_ base: String, rotation: Int, visible: Bool) -> String {
        guard visible, rotation > 0 else { return base }
        return "\(base) R\(rotation)"
    }

    private func stopOnQueue() {
        active = false; generation = UUID(); transport.stop(); transport.onData = nil; parser = IAP2Parser()
        identity = nil; configuration = nil; messageBytes = Data(); sequence = 0x10; acknowledgement = 0
        session = 1; lastPayloadSequence = nil; linked = false; authenticated = false; identified = false; requested = false; controlConnected = false
        attemptIndex = 0; activeDeviceID = ""
        recoveringFromAbnormalEnd = false; rotatesName = false; activeName = ""; identityRotation = 0; rotationBase = 0
        lastAddressText = ""; lastStageText = ""; lastReceivedID = ""; lastSentID = ""
        stopToken = nil; stopAckHandler = nil; teardownToken = nil
    }

    /// CarPlay 媒体端点地址。同机模式下第 1 轮强制走本机回环：
    /// 这样 CarPlay 的 RTSP/视频链路完全不依赖车机热点，车机断电、骑走丢 Wi-Fi
    /// 都不会把 iOS 的 CarPlay 会话弄成「僵尸」；回环被系统拒绝时，后续轮次回退到局域网地址。
    private func sessionAddress(_ configuration: ReceiverConfiguration) -> String {
        guard expectsLocalControl else { return configuration.address }
        return attemptPlan(attemptIndex).useLoopback ? "127.0.0.1" : configuration.address
    }

    private func requestSession(_ configuration: ReceiverConfiguration) throws {
        let address = sessionAddress(configuration)
        let wifi: AccessoryMessages.WiFi? = configuration.skipsWiFiJoin
            ? nil
            : try AccessoryMessages.WiFi(ssid: configuration.ssid, password: configuration.password,
                                         channel: configuration.wifiChannel)
        try send(AccessoryMessages.startSession(address: address, port: configuration.port,
            deviceID: activeDeviceID, wifi: wifi))
        lastAddressText = "\(address):\(configuration.port)"
        if address != configuration.address {
            log("本轮 CarPlay 媒体走本机回环：\(lastAddressText)（与车机 Wi-Fi 解耦）")
        } else if wifi == nil {
            log("模拟器模式：会话请求不带 Wi-Fi 组，直接让 iOS 连当前局域网地址 \(lastAddressText)")
        }
    }

    private func log(_ message: String) { DispatchQueue.main.async { [weak self] in self?.onLog?(message) } }

    private func stage(_ message: String, step: Step? = nil) {
        lastStageText = message
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(message)
            self?.onStage?(message)
            if let step { self?.onStep?(step) }
        }
    }

    private func finish(_ message: String, stage: String? = nil) {
        let dirty = linked || requested || controlConnected
        if dirty {
            CarPlayRecoveryLedger.markFailure(stage: stage ?? String(message.prefix(100)))
        }
        stopOnQueue()
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(message)
            self?.onFinished?(message)
        }
    }

    /// 超时诊断：把 iAP2 停在哪一层、地址、监听器与控制连接的真实状态拼成一行。
    private func diagnosticText() -> String {
        var parts: [String] = []
        parts.append("阶段=\(lastStageText.isEmpty ? "未开始" : lastStageText)")
        parts.append("链路=\(linked ? "已连接" : "未连接")")
        parts.append("认证=\(authenticated ? "完成" : "未完成")")
        parts.append("识别=\(identified ? "完成" : "未完成")")
        parts.append("0x4301=\(requested ? "已发" : "未发")")
        parts.append("地址=\(lastAddressText.isEmpty ? "未确定" : lastAddressText)")
        parts.append("控制连接=\(controlConnected ? "已建立" : "未建立")")
        if let ok = lastSelfProbeOK { parts.append("监听器自连=\(ok ? "成功" : "失败")") }
        if !lastReceivedID.isEmpty { parts.append("最近收=\(lastReceivedID)") }
        if !lastSentID.isEmpty { parts.append("最近发=\(lastSentID)") }
        if let provider = diagnosticProvider {
            let extra = provider()
            if !extra.isEmpty { parts.append(extra) }
        }
        return parts.joined(separator: " · ")
    }

    /// 失败归类：明确是哪一层没过去，写进台账的 lastStage。
    private func controlStageText() -> String {
        if !linked { return "控制连接超时（iAP2 链路未建立）" }
        if !authenticated { return "控制连接超时（配件认证未完成）" }
        if !identified { return "控制连接超时（配件识别未完成）" }
        if !requested { return "控制连接超时（0x4301 未发出）" }
        return "控制连接超时（0x4301 已发，iOS 未拨号到 \(lastAddressText)）"
    }

    private func ack() throws {
        try transport.send(IAP2Packet(control: 0x40, sequence: sequence, acknowledgement: acknowledgement, session: 0).encoded())
    }

    private func send(_ message: IAP2Message) throws {
        sequence &+= 1
        lastSentID = String(format: "0x%04X", message.id)
        try transport.send(IAP2Packet(control: 0x40, sequence: sequence, acknowledgement: acknowledgement,
            session: session, payload: message.encoded()).encoded())
        log(String(format: "发送 iAP2 消息 0x%04X", message.id))
    }

    private func receive(_ data: Data) {
        guard active else { return }
        do {
            for event in try parser.append(data) {
                switch event {
                case .presence: log("本机 iOS 服务已响应 iAP2 在线探测")
                case .packet(let packet):
                    acknowledgement = packet.sequence
                    if packet.control & 0x20 != 0 { throw ProtocolError.malformed("iOS 重置了 iAP2 链路") }
                    if packet.control & 0x80 != 0 {
                        guard packet.payload.count >= 13 else { throw ProtocolError.malformed("iAP2 SYN 长度不足") }
                        session = packet.payload[packet.payload.startIndex + 10]
                        linked = true; try ack(); stage("本机 iAP2 链路已连接，正在等待配件认证")
                        continue
                    }
                    guard linked, packet.session == session, !packet.payload.isEmpty else { continue }
                    try ack()
                    if lastPayloadSequence == packet.sequence { continue }
                    lastPayloadSequence = packet.sequence
                    guard messageBytes.count + packet.payload.count <= 65535 else { throw ProtocolError.limitExceeded("iAP2 控制消息重组") }
                    messageBytes.append(packet.payload)
                    while messageBytes.count >= 6 {
                        let count = Int(messageBytes[messageBytes.startIndex + 2]) * 256 + Int(messageBytes[messageBytes.startIndex + 3])
                        guard count >= 6 else { throw ProtocolError.malformed("控制消息长度") }
                        guard messageBytes.count >= count else { break }
                        let message = try IAP2Message.parse(Data(messageBytes.prefix(count)))
                        messageBytes = Data(messageBytes.dropFirst(count))
                        try handle(message)
                        if !active { return }
                    }
                }
            }
        } catch { finish("本机配件会话失败：\(error.localizedDescription)") }
    }

    private func handle(_ message: IAP2Message) throws {
        guard let identity, let configuration else { return }
        lastReceivedID = String(format: "0x%04X", message.id)
        log(String(format: "收到 iAP2 消息 0x%04X", message.id))
        switch message.id {
        case 0xaa00:
            try send(IAP2Message(id: 0xaa01, parameters: [IAP2Parameter(id: 0, value: identity.certificateChain)]))
        case 0xaa02:
            guard let challenge = message.parameters.first(where: { $0.id == 0 })?.value else { throw ProtocolError.malformed("缺少认证挑战") }
            try send(IAP2Message(id: 0xaa03, parameters: [IAP2Parameter(id: 0, value: identity.sign(challenge: challenge))]))
        case 0xaa04: finish("iOS 拒绝了配件认证（0xAA04）", stage: "配件认证被拒（0xAA04）")
        case 0xaa05: authenticated = true; stage("iOS 已接受配件认证", step: .authenticated)
        case 0x1d00: try send(AccessoryMessages.identification(name: activeName, deviceID: activeDeviceID,
            serial: String(format: "SN%06d", attemptIndex + 1)))
        case 0x1d02:
            identified = true; stage("iOS 已接受配件识别（\(activeName) · 身份 #\(identityRotation)），正在等待 CarPlay 可用通知", step: .identified)
        case 0x1d03:
            let rejected = message.parameters.map { String(format: "%04X:%@", $0.id, $0.value.prefix(32).map { String(format: "%02X", $0) }.joined()) }.joined(separator: ",")
            finish("iOS 拒绝了配件识别（0x1D03）：\(rejected)", stage: "配件识别被拒（0x1D03）")
        case 0x4302:
            let detail = message.parameters.map { String(format: "%04X:%@", $0.id, $0.value.prefix(32).map { String(format: "%02X", $0) }.joined()) }.joined(separator: ",")
            if stopToken != nil || teardownToken != nil {
                // 清场/重建过程中收到拒绝，不算致命，继续按计划重试。
                log("清场期间收到 iOS 拒绝（0x4302）：\(detail)")
            } else {
                finish("iOS 拒绝了 CarPlay 会话请求（0x4302）：\(detail)", stage: "CarPlay 会话请求被拒（0x4302）")
            }
        case 0x4304:
            let handler = stopAckHandler
            stopAckHandler = nil
            if handler == nil { log("系统已确认 CarPlay 会话停止（0x4304）") }
            handler?()
        case 0x4300:
            guard authenticated, identified else { throw ProtocolError.malformed("认证或识别完成前收到 CarPlay 可用通知") }
            var dump: [String] = []
            for group in message.parameters {
                let nested = try IAP2Parameter.parse(group.value)
                dump.append(String(format: "%04X{%@}", group.id,
                    nested.map { String(format: "%04X:%@", $0.id, $0.value.prefix(24).map { String(format: "%02X", $0) }.joined()) }.joined(separator: ",")))
                if let value = nested.first(where: { $0.id == 0 })?.value.first {
                    log("CarPlay 可用传输 \(group.id)：\(value)")
                }
            }
            log("0x4300 原始负载：\(dump.joined(separator: " "))")
            if controlConnected || (!expectsLocalControl && requested) { return }
            try beginCarPlayRequest(configuration)
        default: log(String(format: "未处理的配件消息 0x%04X", message.id))
        }
    }

    private func beginCarPlayRequest(_ configuration: ReceiverConfiguration) throws {
        guard !requested, !carPlayRequestStarted else { return }
        carPlayRequestStarted = true
        guard reusingPreviousIdentity else {
            try startCarPlayRequests(configuration)
            return
        }
        // 沿用旧端点时先问一句「旧会话还在吗」：0x4304 回来才算真的收干净，
        // 这一轮可以直接用同一端点重新发 0x4301，不用再回炉重建一整轮。
        log("沿用旧端点：先发 0x4303 确认上次会话是否还挂在系统里（最多等 2.5 s 的 0x4304）")
        // 2.1.31：8 次实测里 0x4304 要么立刻到、要么永远不来，等 5 s 纯属白等，
        // 把它压到 2.5 s（0.9 s 仍会补发一次 0x4303），冷启动少花 2.5 s。
        requestSessionStop(timeout: 2.5, repeats: true) { [weak self] acked in
            guard let self else { return }
            self.queue.async {
                guard self.active else { return }
                if acked {
                    CarPlayRecoveryLedger.markStopAcked()
                    self.log("旧会话已结束（0x4304）：同一端点重新发起 CarPlay，不再换身份")
                } else {
                    self.log("旧端点没有可收尾的会话（0x4304 未到）：不换身份，继续用端点 #\(self.identityRotation) 发起 CarPlay——iOS 的会话缓存按端点记，换新端点反而丢掉唯一可能认账的那条")
                }
                do { try self.startCarPlayRequests(configuration) }
                catch { self.finish("会话请求失败：\(error)") }
            }
        }
    }

    private func startCarPlayRequests(_ configuration: ReceiverConfiguration) throws {
        guard !requested else { return }
        reusingPreviousIdentity = false
        try requestSession(configuration)
        if expectsLocalControl {
            let run = generation
            for delay in [2.0, 4.5] {
                queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.active, self.generation == run, !self.controlConnected else { return }
                    do { try self.requestSession(configuration) }
                    catch { self.finish("会话重试失败：\(error)") }
                }
            }
        }
        requested = true
        let address = sessionAddress(configuration)
        lastAddressText = "\(address):\(configuration.port)"
        stage(expectsLocalControl
            ? "已请求在 \(address):\(configuration.port) 启动 CarPlay（身份 #\(identityRotation)），会话正在等待 TCP 连接"
            : "已向 \(configuration.name)（\(address):\(configuration.port)）请求 CarPlay。请保持此 App 运行并查看 iPad 画面。",
            step: .requestingCarPlay)
        scheduleSilenceCheck()
        scheduleControlTimeout()
    }

    /// 2.1.32：控制连接倒计时从 0x4301 发出这一秒开始算，不再从建端点算。
    private func scheduleControlTimeout() {
        let run = generation
        let timeout = lastControlTimeout
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, self.active, self.generation == run, self.expectsLocalControl, !self.controlConnected else { return }
            self.handleControlTimeout(run)
        }
    }

    /// 2.1.29：0x4301 发出去 5 s 后，既没有 0x4302（系统回应），也没有控制连接，
    /// 就是「系统没受理这次会话启动」。
    /// 2.1.32：阈值 2 → 3。10:25 那次 iOS 慢了 9 s 才拨回来，前两轮被判成「卡死」，
    /// 其实只是刚切网慢；连续三次、且每次都等满 15 s 才收手，才不会把慢当成死。
    private func scheduleSilenceCheck() {
        let run = generation
        queue.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self, self.active, self.generation == run, self.requested, !self.controlConnected else { return }
            if self.lastReceivedID == "0x4302" { return }
            self.silentStarts += 1
            self.log("0x4301 发出 5 s 后：没有 0x4302、没有控制连接（第 \(self.silentStarts) 次）——系统还没受理，继续等这一轮的控制连接")
            guard self.silentStarts >= 3 else { return }
            self.finish("CarPlay 会话启动连续 \(self.silentStarts) 次无应答：0x4301 已发、0x4302 未到、7000 控制连接未连。0xAA05 认证通过、0x1D02 识别通过、0x4300 可用通知已收到——这不是配件身份的问题，是 iPhone 侧 CarPlay 会话管理器卡住了（换 \(self.silentStarts) 个身份都一样）。请到「运行日志 → CarPlay 卡住时」按指引解卡（killall -9 SpringBoard 或 launchctl reboot userspace），回来点「立即重新连接」，App 会自动用接旧账的第一轮重跑。",
                stage: "CarPlay 会话启动无应答（0x4302 未到）")
        }
    }
}
