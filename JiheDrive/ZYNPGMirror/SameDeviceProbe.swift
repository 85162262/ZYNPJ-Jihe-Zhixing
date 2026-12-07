import Foundation

/// 记录「上一次 CarPlay 会话是否真的收尾过」，用来判断下一次启动前是否需要先清场。
/// 只有收到系统确认（0x4304）才算收尾干净；进程被杀或没等到确认时这个标记会留在磁盘上。
enum CarPlaySessionJournal {
    private static let key = "carPlaySessionWasLive"
    static var sessionWasLive: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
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

    /// 同一次启动内允许重建几次本机配件端点。iOS 的 CarPlay 会话状态是按配件端点缓存的，
    /// 上一次异常收尾后新会话会被忽略；换一个端点标识 + 显式停止旧会话通常就能恢复，不必重启手机。
    private let maxAttempts = 2
    private var attemptIndex = 0
    private var baseDeviceID = ""
    private var activeDeviceID = ""

    /// 上一次会话是不是「没收尾就没了」（App 被上划、车断电、Wi-Fi 突然消失）。
    /// 这种时候 carplayd 会留一条指向已经消失的配件记录，之后同一台车机的启动请求一律被忽略。
    private var recoveringFromAbnormalEnd = false
    private var baseName = ""
    private var activeName = ""
    private var runTag = ""

    /// 0x4303 的等待挂起点：收到 0x4304 提前回调，超时按未确认处理。
    private var stopToken: UUID?
    private var stopAckHandler: (() -> Void)?
    private var teardownToken: UUID?

    var onLog: ((String) -> Void)?
    var onFinished: ((String) -> Void)?
    var onStage: ((String) -> Void)?
    var onStep: ((Step) -> Void)?

    deinit { transport.stop() }

    func start(configuration: ReceiverConfiguration, identity: AccessoryIdentity, expectsLocalControl: Bool = true) {
        queue.async { [weak self] in
            self?.startOnQueue(configuration: configuration, identity: identity, expectsLocalControl: expectsLocalControl)
        }
    }

    func stop(markClean: Bool = true) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.active, self.controlConnected || self.requested else {
                self.stopOnQueue()
                return
            }
            // 2.1.19：媒体链路走本机回环后，离车自动收尾也算「干净结束」——
            // iAP2 链路在本进程里，不随车机热点消失；只有链路已经没了才保留脏标记。
            if markClean, self.linked || self.requested {
                CarPlaySessionJournal.sessionWasLive = false
            }
            self.log("正在结束 CarPlay 会话，等待系统确认（0x4304）…")
            self.requestSessionStop(timeout: 3.5) { [weak self] acked in
                guard let self else { return }
                self.log(acked ? "系统已确认 CarPlay 会话结束" : "未收到 0x4304，链路已发出停止请求")
                self.stopOnQueue()
            }
        }
    }

    func didConnectControl() {
        queue.async { [weak self] in
            guard let self, self.active else { return }
            self.controlConnected = true
            self.recoveringFromAbnormalEnd = false
            CarPlaySessionJournal.sessionWasLive = true
            self.stage("CarPlay 控制连接已建立，正在协商会话", step: .controlConnected)
        }
    }

    private func startOnQueue(configuration: ReceiverConfiguration, identity: AccessoryIdentity, expectsLocalControl: Bool) {
        stopOnQueue()
        active = true
        self.identity = identity
        self.configuration = configuration
        self.expectsLocalControl = expectsLocalControl
        self.baseDeviceID = configuration.deviceID
        self.baseName = configuration.name
        self.attemptIndex = 0
        self.recoveringFromAbnormalEnd = CarPlaySessionJournal.sessionWasLive
        self.runTag = recoveringFromAbnormalEnd ? String(format: "%02X", Int.random(in: 0...255)) : ""
        beginAttempt()
        if recoveringFromAbnormalEnd {
            log("上次 CarPlay 会话是异常结束的（App 被清掉或车断电），本轮会用新的配件名称 \(activeName) 让系统当成一台新车机")
        }
    }

    /// 建立一次本机配件端点并跑完整条 iAP2 握手。重试时整段重来，但换一个端点标识。
    private func beginAttempt() {
        guard active, let configuration, let identity else { return }
        let run = UUID()
        generation = run
        transport.stop()
        parser = IAP2Parser()
        messageBytes = Data()
        sequence = 0x10; acknowledgement = 0; session = 1
        lastPayloadSequence = nil
        linked = false; authenticated = false; identified = false
        requested = false; controlConnected = false
        stopToken = nil; stopAckHandler = nil
        activeDeviceID = Self.rotatedDeviceID(baseDeviceID, attempt: attemptIndex)
        // 异常结束后的第一轮就换名字；正常启动沿用配置里的名字。
        if !runTag.isEmpty {
            activeName = "\(baseName) \(runTag)"
        } else if attemptIndex > 0 {
            activeName = "\(baseName) \(attemptIndex + 1)"
        } else {
            activeName = baseName
        }

        transport.onData = { [weak self] data in
            self?.queue.async {
                self?.receive(data)
            }
        }
        do {
            // Use transport type 2 for a Wi-Fi accessory connection.
            try transport.start(withIdentifier: activeDeviceID, transportType: 2)
            stage("已创建本机配件端点（传输类型 2，第 \(attemptIndex + 1)/\(maxAttempts) 次 · \(activeDeviceID)），正在建立 iAP2", step: .linking)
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
                self.finish("会话启动超时（链路=\(self.linked)，认证=\(self.authenticated)，识别=\(self.identified)）")
            }
            queue.asyncAfter(deadline: .now() + 12) { [weak self] in
                guard let self, self.active, self.generation == run, self.expectsLocalControl, !self.controlConnected else { return }
                self.handleControlTimeout(run)
            }
        } catch { finish("本机传输失败：\(error.localizedDescription)") }
    }

    /// 控制连接迟迟不来：先把旧会话停掉（等 0x4304，最多 3 秒），再换一个配件端点标识重来。
    private func handleControlTimeout(_ run: UUID) {
        guard active, generation == run, expectsLocalControl, !controlConnected else { return }
        guard attemptIndex + 1 < maxAttempts else {
            CarPlaySessionJournal.sessionWasLive = false
            finish("已用 \(maxAttempts) 个配件身份尝试（本机回环 + 局域网），iPhone 仍未建立 CarPlay 控制连接。这是 iOS 侧 CarPlay 会话卡死，App 内已无法自愈：请在 NewTerm 里 sudo -i 后执行 launchctl reboot userspace（保留越狱，约 10–30 秒），或重启 iPhone。")
            return
        }
        attemptIndex += 1
        stage("CarPlay 控制连接超时，正在重建会话（第 \(attemptIndex + 1)/\(maxAttempts) 次）…")
        let token = UUID()
        teardownToken = token
        generation = token
        requestSessionStop(timeout: 3.0) { [weak self] acked in
            guard let self, self.active, self.teardownToken == token else { return }
            self.teardownToken = nil
            self.log(acked ? "系统已确认旧会话结束，立即重建配件端点" : "仍未收到 0x4304，直接重建配件端点")
            self.beginAttempt()
        }
    }

    /// 在现有 iAP2 链路上请求系统结束 CarPlay 会话，并等待 0x4304。
    /// 回调参数表示是否收到确认；链路没建立或发送失败会立刻回调 false。
    private func requestSessionStop(timeout: TimeInterval, completion: @escaping (Bool) -> Void) {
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
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, self.stopToken == token else { return }
            self.stopToken = nil
            self.stopAckHandler = nil
            completion(false)
        }
    }

    /// 每次重试换一个端点标识：CarPlay 的会话缓存是按配件来的，换标识等于换一台“新配件”。
    private static func rotatedDeviceID(_ base: String, attempt: Int) -> String {
        guard attempt > 0 else { return base }
        var parts = base.split(separator: ":").map(String.init)
        guard parts.count == 6, var tail = UInt8(parts[5], radix: 16) else { return base }
        var candidate = (tail & 0xFC) | UInt8(attempt & 0x03)
        if candidate == tail { candidate = (tail & 0xFC) | UInt8((attempt + 1) & 0x03) }
        tail = candidate
        parts[5] = String(format: "%02X", tail)
        return parts.joined(separator: ":")
    }

    private func stopOnQueue() {
        active = false; generation = UUID(); transport.stop(); transport.onData = nil; parser = IAP2Parser()
        identity = nil; configuration = nil; messageBytes = Data(); sequence = 0x10; acknowledgement = 0
        session = 1; lastPayloadSequence = nil; linked = false; authenticated = false; identified = false; requested = false; controlConnected = false
        attemptIndex = 0; activeDeviceID = ""
        recoveringFromAbnormalEnd = false; runTag = ""; activeName = ""
        stopToken = nil; stopAckHandler = nil; teardownToken = nil
    }

    /// CarPlay 媒体端点地址。同机模式下第 1 轮强制走本机回环：
    /// 这样 CarPlay 的 RTSP/视频链路完全不依赖车机热点，车机断电、骑走丢 Wi-Fi
    /// 都不会把 iOS 的 CarPlay 会话弄成「僵尸」；回环被系统拒绝时，后续轮次回退到局域网地址。
    private func sessionAddress(_ configuration: ReceiverConfiguration) -> String {
        guard expectsLocalControl else { return configuration.address }
        return attemptIndex == 0 ? "127.0.0.1" : configuration.address
    }

    private func requestSession(_ configuration: ReceiverConfiguration) throws {
        let address = sessionAddress(configuration)
        let wifi: AccessoryMessages.WiFi? = configuration.skipsWiFiJoin
            ? nil
            : try AccessoryMessages.WiFi(ssid: configuration.ssid, password: configuration.password,
                                         channel: configuration.wifiChannel)
        try send(AccessoryMessages.startSession(address: address, port: configuration.port,
            deviceID: activeDeviceID, wifi: wifi))
        if address != configuration.address {
            log("本轮 CarPlay 媒体走本机回环：\(address):\(configuration.port)（与车机 Wi-Fi 解耦）")
        } else if wifi == nil {
            log("模拟器模式：会话请求不带 Wi-Fi 组，直接让 iOS 连当前局域网地址 \(address):\(configuration.port)")
        }
    }

    private func log(_ message: String) { DispatchQueue.main.async { [weak self] in self?.onLog?(message) } }

    private func stage(_ message: String, step: Step? = nil) {
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(message)
            self?.onStage?(message)
            if let step { self?.onStep?(step) }
        }
    }

    private func finish(_ message: String) {
        stopOnQueue()
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(message)
            self?.onFinished?(message)
        }
    }

    private func ack() throws {
        try transport.send(IAP2Packet(control: 0x40, sequence: sequence, acknowledgement: acknowledgement, session: 0).encoded())
    }

    private func send(_ message: IAP2Message) throws {
        sequence &+= 1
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
        log(String(format: "收到 iAP2 消息 0x%04X", message.id))
        switch message.id {
        case 0xaa00:
            try send(IAP2Message(id: 0xaa01, parameters: [IAP2Parameter(id: 0, value: identity.certificateChain)]))
        case 0xaa02:
            guard let challenge = message.parameters.first(where: { $0.id == 0 })?.value else { throw ProtocolError.malformed("缺少认证挑战") }
            try send(IAP2Message(id: 0xaa03, parameters: [IAP2Parameter(id: 0, value: identity.sign(challenge: challenge))]))
        case 0xaa04: finish("iOS 拒绝了配件认证（0xAA04）")
        case 0xaa05: authenticated = true; stage("iOS 已接受配件认证", step: .authenticated)
        case 0x1d00: try send(AccessoryMessages.identification(name: activeName, deviceID: activeDeviceID,
            serial: String(format: "SN%06d", attemptIndex + 1)))
        case 0x1d02:
            identified = true; stage("iOS 已接受配件识别（\(activeName)），正在等待 CarPlay 可用通知", step: .identified)
        case 0x1d03:
            let rejected = message.parameters.map { String(format: "%04X:%@", $0.id, $0.value.prefix(32).map { String(format: "%02X", $0) }.joined()) }.joined(separator: ",")
            finish("iOS 拒绝了配件识别（0x1D03）：\(rejected)")
        case 0x4302:
            let detail = message.parameters.map { String(format: "%04X:%@", $0.id, $0.value.prefix(32).map { String(format: "%02X", $0) }.joined()) }.joined(separator: ",")
            if stopToken != nil || teardownToken != nil {
                // 清场/重建过程中收到拒绝，不算致命，继续按计划重试。
                log("清场期间收到 iOS 拒绝（0x4302）：\(detail)")
            } else {
                finish("iOS 拒绝了 CarPlay 会话请求（0x4302）：\(detail)")
            }
        case 0x4304:
            let handler = stopAckHandler
            stopAckHandler = nil
            if handler == nil { log("系统已确认 CarPlay 会话停止（0x4304）") }
            handler?()
        case 0x4300:
            guard authenticated, identified else { throw ProtocolError.malformed("认证或识别完成前收到 CarPlay 可用通知") }
            for group in message.parameters {
                let nested = try IAP2Parameter.parse(group.value)
                if let value = nested.first(where: { $0.id == 0 })?.value.first {
                    log("CarPlay 可用传输 \(group.id)：\(value)")
                }
            }
            if controlConnected || (!expectsLocalControl && requested) { return }
            try beginCarPlayRequest(configuration)
        default: log(String(format: "未处理的配件消息 0x%04X", message.id))
        }
    }

    private func beginCarPlayRequest(_ configuration: ReceiverConfiguration) throws {
        guard !requested else { return }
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
        stage(expectsLocalControl
            ? "已请求在 \(address):\(configuration.port) 启动 CarPlay，会话正在等待 TCP 连接"
            : "已向 \(configuration.name)（\(address):\(configuration.port)）请求 CarPlay。请保持此 App 运行并查看 iPad 画面。",
            step: .requestingCarPlay)
    }
}
