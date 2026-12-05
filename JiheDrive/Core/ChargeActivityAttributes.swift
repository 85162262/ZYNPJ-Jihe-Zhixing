import Foundation
import ActivityKit

/// 灵动岛 / 锁屏 Live Activity：车辆充电进度（本地开启，不走 APNs）
/// ActivityKit 的 ActivityContent API 从 iOS 16.2 起可用；16.0/16.1 直接跳过。
@available(iOS 16.2, *)
struct ChargeActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var soc: Int
        var rangeKm: Int
        var charging: Bool
        var etaText: String
        var vehicleName: String
        var batteryName: String
        var currentAmps: Double?
        var powerWatts: Double?
        /// 本次已充入电量（kWh）与电费
        var sessionKWh: Double
        var sessionCost: Double
        /// 本月累计：次数 / 电量 / 电费
        var monthCount: Int
        var monthKWh: Double
        var monthCost: Double
        var updatedAt: Date
    }

    var vin: String
}
