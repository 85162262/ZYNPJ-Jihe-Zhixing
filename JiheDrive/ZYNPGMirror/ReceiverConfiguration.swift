import Foundation
import Darwin
import Security

struct ReceiverConfiguration {
    var name = "ZYNPG_JH"
    var address: String
    var ssid: String
    var password: String
    var port: UInt16 = 7000
    var width = 1024
    var height = 600
    /// CarPlay 主屏按 30 FPS 请求，iPhone 侧采集/编码量直接减半。
    /// 2.1.9 首次实测无 7000 连接，重启 iPhone 后同一份 30 FPS 代码正常连上，
    /// 说明那次是 iPhone CarPlay 会话缓存问题，不是 30 FPS 本身不可用。
    var maxFPS = 30
    var zeehoFPS = ZeehoOutput.defaultFPS
    /// 2.1.23：60 FPS 下实测会压垮 1024×600 的抓屏→编码→仪表链路：
    /// 锁屏/后台时链路一抖，仪表就收不到有效帧并关掉 10922 会话；
    /// 2.1.22 实车还出过一份 60 FPS 下的堆损坏 SIGABRT（malloc tiny freelist 被写坏）。
    /// 25/30 FPS 同样场景稳定，所以把 60 FPS 从选项里移除，并把上限钳到 30。
    ///
    /// 2.1.35：按实车需要把 60 FPS 放回选项，但降级保护全部保留——选中 60 会先弹确认，
    /// 低电量仍钳到 30、热压力仍降到 25、锁屏/后台仍降到 15。
    /// 另外 60 档会同时把 CarPlay 主屏请求抬到 60（见 configureDisplay），
    /// 否则仪表拿到的还是同一批 30 FPS 帧，只是重复编一遍，白烧两倍编码。
    static let zeehoFPSMax = 60
    static let zeehoFPSOptions: [Int] = [60, 30, 25, 20]

    static func zeehoFPSLabel(_ fps: Int) -> String {
        switch fps {
        case 60: "60 FPS（实验·发热高）"
        case 30: "30 FPS（推荐·均衡）"
        case 25: "25 FPS（稳·省电）"
        case 20: "20 FPS（最省电）"
        default: "\(min(fps, zeehoFPSMax)) FPS"
        }
    }
    var videoCodec: VideoCodec = .h264
    var wifiChannel: UInt8 = 36
    var audioEnabled = false
    var rightHandDrive = false
    let deviceID: String
    /// 调试用：手机与 PC 已在同一局域网，不需要把极核热点名/密码交给 iOS，
    /// 会话请求里省略无线网络组，避免空 SSID 触发「数据格式错误」。
    var skipsWiFiJoin = false
    var zeehoAddress: String? = "192.168.0.1"
    var zeehoPhoneInfo: ZeehoPhoneInfo?
    var zeehoKeyControlEnabled = true
    var zeehoCustomLeftDoubleTapAction: ZeehoCustomLeftDoubleTapAction = .playPause
    var zeehoKeyMap = ZeehoKeyMapConfig.load()
    var ultraDisplayMode: UltraDisplayMode = .overlayBar
    /// 声明 altScreen 后 iPhone 会把画面改走副屏 111，主屏 110 不再建流，
    /// 极核仪表等不到帧会在约 11 秒后关掉媒体控制会话。默认关闭，只走 110。
    var altScreenEnabled = false
    /// 2.1.38：把 CarPlay 主屏 declare 成触摸屏（features 0x1A / primaryInputDevice 1），
    /// 手机预览画面上的点按会通过 hidSendReport 回传给 iPhone。
    /// 关掉就回到老行为：纯旋钮（3 / 0x02），焦点环常显。
    var previewTouchEnabled = true
    /// Physical width declared to the iPhone; larger values fit more (smaller) icons per page.
    var widthPhysicalMM = CarPlayInfo.defaultWidthPhysicalMM
    /// Square PNG (≤ 192 px) for the car button on the CarPlay home screen; nil hides it.
    var oemIconPNG: Data?
    var oemIconLabel = "ZYNPG_JH"

    /// Choices for "CarPlay 图标大小", as declared screen widths.
    static let iconSizes: [(title: String, widthMM: Int)] = [("大", 125), ("默认", 200), ("较小", 250), ("最小", 300)]

    /// CarPlay day/night appearance. Raw values are persisted.
    enum Appearance: Int, CaseIterable {
        case system = 0, light = 1, dark = 2
        var title: String { ["跟随系统", "白天", "夜间"][rawValue] }
    }

    enum UltraDisplayMode: Int, CaseIterable, Sendable {
        case overlayBar = 0
        case fullCluster = 1
        case off = 2
        case fusionMap = 3

        var title: String {
            switch self {
            case .overlayBar: "CarPlay + 悬浮条"
            case .fullCluster: "全屏数字仪表"
            case .off: "纯 CarPlay"
            case .fusionMap: "融合地图仪表"
            }
        }
    }

    enum DisconnectAutoStop: Int, CaseIterable, Sendable {
        // 2.1.19：车机链路一断就尽快收尾。CarPlay 媒体已走本机回环，
        // 会话本身不依赖热点，5 秒足够滤掉偶发丢包，又能避免“车已断电、
        // 会话还挂着”的长窗口——这个窗口里一旦 App 被上划，iOS 就会留下僵死会话。
        case sec5 = 5
        case sec15 = 15
        case sec30 = 30
        case sec60 = 60
        case sec120 = 120
        case disabled = 0

        static let defaultOption: DisconnectAutoStop = .sec5

        var title: String {
            switch self {
            case .sec5: "5 秒（离车保护）"
            case .sec15: "15 秒"
            case .sec30: "30 秒"
            case .sec60: "60 秒"
            case .sec120: "2 分钟"
            case .disabled: "关闭"
            }
        }
    }

    static func isSameSubnet24(_ lhs: String, _ rhs: String) -> Bool {
        var addrA = in_addr()
        var addrB = in_addr()
        guard inet_pton(AF_INET, lhs, &addrA) == 1,
              inet_pton(AF_INET, rhs, &addrB) == 1 else {
            return false
        }
        let mask: UInt32 = 0xFFFF_FF00
        return (UInt32(bigEndian: addrA.s_addr) & mask) == (UInt32(bigEndian: addrB.s_addr) & mask)
    }

    static func wifiIPv4Address() -> String? {
        localIPv4Addresses(interface: "en0").first
    }

    static func localIPv4Address(inSameSubnet24As target: String) -> String? {
        let localCandidates = localIPv4Addresses(skipCellular: true)
        return localCandidates.first { $0 != target && isSameSubnet24($0, target) }
    }

    static func localIPv4Addresses(interface: String? = nil, skipCellular: Bool = false) -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var result: [String] = []
        var current = first
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            let name = String(cString: entry.pointee.ifa_name)
            if skipCellular && name.hasPrefix("pdp_ip") { continue }
            guard interface == nil || interface == name,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(cString: host)
                if (interface != nil || skipCellular) && (value.hasPrefix("169.254.") || value.hasPrefix("0.")) { continue }
                if name == "en0" { result.insert(value, at: 0) }
                else { result.append(value) }
            }
        }
        return result
    }

    static func persistentDeviceID() -> String {
        if let existing = UserDefaults.standard.string(forKey: "receiverDeviceID") { return existing }
        var random = [UInt8](repeating: 0, count: 6)
        _ = SecRandomCopyBytes(kSecRandomDefault, random.count, &random)
        random[0] = (random[0] | 2) & 0xfe
        let value = random.map { String(format: "%02X", $0) }.joined(separator: ":")
        UserDefaults.standard.set(value, forKey: "receiverDeviceID")
        return value
    }

    func validate(requiresLocalAddress: Bool = true, requiresWiFiCredentials: Bool = true) throws {
        var parsed = in_addr()
        guard inet_pton(AF_INET, address, &parsed) == 1 else {
            throw ConfigurationError("请选择有效的 IPv4 地址。")
        }
        if requiresLocalAddress && !Self.localIPv4Addresses().contains(address) {
            throw ConfigurationError("请选择属于本机当前网络连接的 IP 地址。")
        }
        guard (320...3840).contains(width), (320...3840).contains(height), width % 2 == 0, height % 2 == 0,
              width * height <= 3840 * 2160,
              (30...60).contains(maxFPS), maxFPS % 5 == 0,
              (15...60).contains(zeehoFPS),
              (100...400).contains(widthPhysicalMM) else {
            throw ConfigurationError("请选择受支持的分辨率和帧率。")
        }
        if let zeehoAddress {
            var target = in_addr()
            guard inet_pton(AF_INET, zeehoAddress, &target) == 1, zeehoAddress != address,
                  !zeehoAddress.hasPrefix("127."), !zeehoAddress.hasPrefix("0."),
                  !zeehoAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000 else {
                throw ConfigurationError("请输入有效的极核仪表 IPv4 地址，与本机 IP 不同。")
            }
        }
        guard requiresWiFiCredentials else { return }
        guard !ssid.isEmpty, ssid.utf8.count <= 32 else {
            throw ConfigurationError(ssid.isEmpty ? "启动前请输入 Wi-Fi 名称。" : "Wi-Fi 名称不能超过 32 个 UTF-8 字节。")
        }
        guard password.isEmpty || (8...63).contains(password.utf8.count) else {
            throw ConfigurationError("请输入 8–63 字节的 Wi-Fi 密码，开放网络则留空。")
        }
    }
}

struct ConfigurationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
