import Foundation

/// iAP2 accessory identification and wireless session request fields.
public enum AccessoryMessages {
    public struct WiFi {
        public let ssid: String
        public let password: String
        public let channel: UInt8
        public init(ssid: String, password: String, channel: UInt8 = 36) throws {
            guard (1...32).contains(ssid.utf8.count), !ssid.contains("\0"),
                  password.isEmpty || ((8...63).contains(password.utf8.count) && !password.contains("\0")),
                  (1...196).contains(channel) else {
                throw ProtocolError.malformed("Wi-Fi name, password or channel")
            }
            self.ssid = ssid; self.password = password; self.channel = channel
        }
    }
    private static func string(_ id: UInt16, _ value: String) -> IAP2Parameter {
        IAP2Parameter(id: id, value: Data(value.utf8) + Data([0]))
    }
    private static func group(_ id: UInt16, _ values: [IAP2Parameter]) throws -> IAP2Parameter {
        IAP2Parameter(id: id, value: try values.reduce(into: Data()) { $0.append(try $1.encoded()) })
    }
    public static func identification(name: String, deviceID: String) throws -> IAP2Message {
        let mac = deviceID.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard mac.count == 6 else { throw ProtocolError.malformed("accessory device ID") }
        var fields = [string(0, name), string(1, "CP-Receiver-1"), string(2, "OEM"), string(3, "SN000001"),
            string(4, "1.0.0"), string(5, "1.0.0"),
            IAP2Parameter(id: 6, value: Data([0x43, 1])), IAP2Parameter(id: 7, value: Data([0x43, 0])),
            IAP2Parameter(id: 8, value: Data([0])), IAP2Parameter(id: 9, value: Data([0, 0])),
            string(12, "en"), string(13, "en")]
        fields.append(try group(16, [IAP2Parameter(id: 0, value: Data([0, 1])), string(1, "USBHost"),
            IAP2Parameter(id: 2, value: Data()), IAP2Parameter(id: 3, value: Data([1])), IAP2Parameter(id: 4, value: Data())]))
        fields.append(try group(17, [IAP2Parameter(id: 0, value: Data([0, 2])), string(1, "Bluetooth"),
            IAP2Parameter(id: 2, value: Data()), IAP2Parameter(id: 3, value: Data(mac))]))
        fields.append(try group(24, [IAP2Parameter(id: 0, value: Data([0, 3])), string(1, "WiFiCarPlay"),
            IAP2Parameter(id: 2, value: Data()), IAP2Parameter(id: 4, value: Data())]))
        return IAP2Message(id: 0x1d01, parameters: fields)
    }
    /// iPhone 发 0x5702 请求配件热点信息时回复 0x5703。
    /// 参数顺序按 AirPlay/iAP2 的 Wireless CarPlay 约定：SSID / 密码 / 安全类型 / 信道。
    public static func wifiConfiguration(_ wifi: WiFi) -> IAP2Message {
        IAP2Message(id: 0x5703, parameters: [
            string(1, wifi.ssid), string(2, wifi.password),
            IAP2Parameter(id: 3, value: Data([wifi.password.isEmpty ? 0 : 2])),
            IAP2Parameter(id: 4, value: Data([wifi.channel]))
        ])
    }

    public static func startSession(address: String, port: UInt16, deviceID: String,
                                    publicKeyHex: String, wifi: WiFi? = nil) throws -> IAP2Message {
        // iOS 16 的 0x4301：param 2 是 AirPlay RTSP 端口，param 3 是接收端 deviceID，
        // param 4 必须带接收端 Ed25519 公钥（小写 hex），param 5 是 280.33.8；
        // 少了公钥时 iOS 会接受消息，但不会向 7000 建 AirPlay 会话。
        let portBytes = Data([0, 0, UInt8(truncatingIfNeeded: port >> 8), UInt8(truncatingIfNeeded: port)])
        var fields: [IAP2Parameter] = []
        if let wifi {
            // 无线 CarPlay：只带 WirelessAttributes，不再塞 group 0 的 USB 地址，
            // 否则 iOS 16 可能按有线传输去等 USB，永远不来连 7000。
            // group 1 的 0x0003 按协议是 link-local IPv6；这里不写 IPv4，
            // 让 iOS 走 _airplay._tcp 的 host 解析，避免 4 字节地址被当成 IPv6 解析失败。
            fields.append(try group(1, [string(0, wifi.ssid), string(1, wifi.password),
                IAP2Parameter(id: 2, value: Data([wifi.channel])),
                IAP2Parameter(id: 4, value: Data([wifi.password.isEmpty ? 0 : 2]))]))
        } else {
            fields.append(try group(0, [string(0, address)]))
        }
        fields += [IAP2Parameter(id: 2, value: portBytes), string(3, deviceID),
                   string(4, publicKeyHex), string(5, "280.33.8")]
        return IAP2Message(id: 0x4301, parameters: fields)
    }
}
