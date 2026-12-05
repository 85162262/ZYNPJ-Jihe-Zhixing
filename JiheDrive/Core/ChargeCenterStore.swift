import Combine
import Foundation
import UserNotifications

/// 充电统计、电价、完成提醒与 Bark 推送。全部本地持久化，不依赖服务端。
/// 「本月充电」完全由 App 在充电时后台累计：次数 / 电量 / 电费都是实时算出来的。
final class ChargeCenterStore: ObservableObject {
    struct MonthStats {
        let count: Int
        let kWh: Double
        let cost: Double
        /// 数据来源说明（App 实时 / App 本地）
        let source: String
    }

    static let shared = ChargeCenterStore()

    private enum Key {
        static let price = "chargeElectricityPrice"
        static let bark = "chargeBarkURL"
        static let notify = "chargeCompletionNotify"
        static let key = "amapWebKey"
    }

    private let defaults = UserDefaults.standard

    @Published var pricePerKWh: Double {
        didSet {
            defaults.set(pricePerKWh, forKey: Key.price)
            // 电价同时写进 App Group，小组件按同一单价算电费
            ChargeSession.store.set(pricePerKWh, forKey: ChargeSession.priceKey)
            objectWillChange.send()
        }
    }
    @Published var barkURL: String {
        didSet { defaults.set(barkURL, forKey: Key.bark) }
    }
    @Published var notifyEnabled: Bool {
        didSet { defaults.set(notifyEnabled, forKey: Key.notify) }
    }
    @Published private(set) var records: [ChargeRecord]
    @Published private(set) var lastBarkMessage: String?
    /// 当前充电会话（充电中才有 active=true），供界面实时展示
    @Published private(set) var session: ChargeSessionState

    private init() {
        let savedPrice = defaults.object(forKey: Key.price) as? Double
        pricePerKWh = savedPrice ?? 0.60
        barkURL = defaults.string(forKey: Key.bark) ?? ""
        notifyEnabled = defaults.bool(forKey: Key.notify)
        records = ChargeSession.loadRecords()
        session = ChargeSession.load()
        // 首次启动把电价写进 App Group，小组件电费口径一致
        ChargeSession.store.set(pricePerKWh, forKey: ChargeSession.priceKey)
    }

    // MARK: - 统计

    func monthlyStats(battery: BatteryInfo?) -> MonthStats {
        let totals = ChargeSession.monthTotals(price: pricePerKWh)
        let source: String
        if totals.active {
            source = "App 实时计算"
        } else if totals.count > 0 {
            source = "App 本地记录"
        } else {
            source = "等待充电数据"
        }
        return MonthStats(count: totals.count, kWh: totals.kWh, cost: totals.cost, source: source)
    }

    var activeSession: ChargeSessionState? {
        session.active ? session : nil
    }

    /// 本次充电已充入电量与电费（充电中用于实时展示）
    var currentEnergy: Double { session.active ? session.energyKWh : 0 }
    var currentCost: Double { currentEnergy * pricePerKWh }

    static func amapKey() -> String {
        let saved = UserDefaults.standard.string(forKey: Key.key)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return saved.isEmpty ? "f4a9d2af73baa386f745df84b4eeb777" : saved
    }

    static func saveAmapKey(_ key: String) {
        UserDefaults.standard.set(key.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.key)
    }

    // MARK: - 充电过程

    /// 每次拿到新的电池读数时调用。充电中实时累计电量；“充电中 -> 非充电”落一条月度记录。
    func ingest(battery: BatteryInfo?, vin: String? = nil) {
        guard let battery else { return }
        let previous = session
        let updated = ChargeSession.ingest(battery, vin: vin)
        session = updated
        guard previous.active, !updated.active else { return }

        // 一次充电结束
        let delta = max(0, updated.lastSOC - updated.startSOC)
        let energy = ChargeSession.energy(of: updated)
        if delta >= 2 || energy > 0.05 {
            append(record: ChargeRecord(
                id: UUID().uuidString,
                vin: updated.vin.isEmpty ? (vin ?? "") : updated.vin,
                date: Date(),
                startSOC: updated.startSOC,
                endSOC: updated.lastSOC,
                kWh: energy
            ))
        }

        let full = updated.lastSOC >= 95
            || battery.stateText.contains("充满")
            || battery.stateText.contains("完成")
        if full {
            notifyCompletion(soc: updated.lastSOC, energy: energy)
        }
    }

    func refreshSession() {
        session = ChargeSession.load()
    }

    private func append(record: ChargeRecord) {
        records.append(record)
        if records.count > 500 { records.removeFirst(records.count - 500) }
        ChargeSession.saveRecords(records)
    }

    // MARK: - 通知

    func setNotify(_ enabled: Bool) {
        notifyEnabled = enabled
        guard enabled else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func sendTest() {
        notifyCompletion(soc: 100, energy: 1.2, test: true)
    }

    private func notifyCompletion(soc: Int, energy: Double, test: Bool = false) {
        let title = test ? "充电提醒测试" : "充电完成"
        let body = test
            ? "如果你看到这条通知，系统通知通道正常。"
            : "当前电量 \(soc)%" + (energy > 0 ? "，本次约充入 \(String(format: "%.2f", energy)) 度" : "")
        if notifyEnabled || test {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: "charge-\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            UNUserNotificationCenter.current().add(request)
        }
        if !barkURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sendBark(title: title, body: body)
        }
    }

    private func sendBark(title: String, body: String) {
        let trimmed = barkURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme != nil else {
            lastBarkMessage = "Bark 地址格式不正确"
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "title": title,
            "body": body,
            "group": "极核充电",
            "sound": "bell",
            "isArchive": 1,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        URLSession.shared.dataTask(with: request) { [weak self] _, response, error in
            DispatchQueue.main.async {
                if let error {
                    self?.lastBarkMessage = "Bark 失败：\(error.localizedDescription)"
                } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    self?.lastBarkMessage = "Bark 返回 HTTP \(http.statusCode)"
                } else {
                    self?.lastBarkMessage = "Bark 已发送"
                }
            }
        }.resume()
    }
}
