import Foundation
import Combine

/// 最近一次有效的 ANT BMS 读数，供车首页「真实续航预估」等功能共享。
/// CarWithin 的 BMS 控制器每秒刷新，写入这里后首页无需打开第二页也能拿到数据。
final class BMSLiveStore: ObservableObject {
    static let shared = BMSLiveStore()

    /// 最近一次有效读数（断开后保留最后一份，用 fresh 区分是否实时）。
    @Published private(set) var latest: ANTBMSReading?
    /// 最近一次收到有效读数的时刻。
    @Published private(set) var updatedAt: Date?
    /// 是否在最近 15 秒内收到过有效读数。
    @Published private(set) var fresh = false

    /// 用于按时间回溯剩余电量的小历史，仅保留最近 6 小时。
    private(set) var history: [BMSLivePoint] = []
    private var lastHistoryAt = Date.distantPast

    private init() {}

    var isFresh: Bool {
        guard let updatedAt else { return false }
        return Date().timeIntervalSince(updatedAt) <= 15
    }

    func update(_ reading: ANTBMSReading?, enabled: Bool) {
        guard enabled else {
            clear()
            return
        }
        guard let reading else {
            fresh = false
            return
        }
        latest = reading
        updatedAt = Date()
        fresh = true

        let now = Date()
        if now.timeIntervalSince(lastHistoryAt) >= 10 {
            lastHistoryAt = now
            history.append(BMSLivePoint(date: now,
                                        remainingAh: reading.remainingAh,
                                        voltage: reading.voltage,
                                        stateOfCharge: reading.stateOfCharge))
            if history.count > 720 {
                history.removeFirst(history.count - 720)
            }
            let cutoff = now.addingTimeInterval(-6 * 60 * 60)
            if let firstRecent = history.firstIndex(where: { $0.date >= cutoff }), firstRecent > 0 {
                history.removeFirst(firstRecent)
            }
        }
    }

    func clear() {
        latest = nil
        updatedAt = nil
        fresh = false
        history.removeAll()
        lastHistoryAt = .distantPast
    }

    /// 返回最接近指定时刻的历史点，超出容差返回 nil。
    func point(nearest date: Date, tolerance: TimeInterval = 600) -> BMSLivePoint? {
        guard let point = history.min(by: {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }) else { return nil }
        return abs(point.date.timeIntervalSince(date)) <= tolerance ? point : nil
    }
}

struct BMSLivePoint {
    let date: Date
    let remainingAh: Double
    let voltage: Double
    let stateOfCharge: Int

    var remainingWh: Double { remainingAh * voltage }
}
