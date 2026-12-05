import Foundation
import ActivityKit

#if !WIDGET_EXTENSION
@available(iOS 16.2, *)
enum ChargeLiveActivityController {
    static func sync(vehicle: Vehicle, battery: BatteryInfo?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let liveBattery = battery.flatMap { $0.id.hasPrefix("vehicle-") ? nil : $0 }
        let charging = liveBattery?.isLiveCharging == true
        let soc = min(max(liveBattery?.level ?? 0, 0), 100)
        let range = liveBattery?.rangeKm ?? vehicle.rangeKm
        let eta = etaText(battery: charging ? liveBattery : nil, charging: charging)
        let batteryName = {
            let name = liveBattery?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return name.isEmpty ? "动力电池" : name
        }()
        let powerWatts = liveBattery?.power ?? {
            guard let amps = liveBattery?.current, let volts = liveBattery?.voltage, volts > 0 else { return nil }
            return abs(amps) * volts
        }()
        let price = ChargeSession.price()
        let session = ChargeSession.load()
        let month = ChargeSession.monthTotals(price: price)
        let sessionKWh = ChargeSession.energy(of: session)
        let state = ChargeActivityAttributes.ContentState(
            soc: soc,
            rangeKm: range,
            charging: charging,
            etaText: eta,
            vehicleName: vehicle.name,
            batteryName: batteryName,
            currentAmps: liveBattery?.current,
            powerWatts: powerWatts,
            sessionKWh: sessionKWh,
            sessionCost: sessionKWh * price,
            monthCount: month.count,
            monthKWh: month.kWh,
            monthCost: month.cost,
            updatedAt: Date()
        )
        let stale = Date().addingTimeInterval(45 * 60)
        let content = ActivityContent(state: state, staleDate: stale)

        let vin = vehicle.vinNo
        for leftover in Activity<ChargeActivityAttributes>.activities where leftover.attributes.vin != vin {
            Task { await leftover.end(nil, dismissalPolicy: .immediate) }
        }
        let existing = Activity<ChargeActivityAttributes>.activities.filter { $0.attributes.vin == vin }
        if charging {
            if let activity = existing.first {
                Task { await activity.update(content) }
            } else {
                let attributes = ChargeActivityAttributes(vin: vin)
                _ = try? Activity.request(attributes: attributes, content: content, pushType: nil)
            }
        } else {
            for activity in Activity<ChargeActivityAttributes>.activities {
                Task { await activity.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }

    private static func etaText(battery: BatteryInfo?, charging: Bool) -> String {
        guard charging else { return "未充电" }
        let soc = min(max(battery?.level ?? 0, 0), 100)
        if soc >= 100 { return "已充满" }
        let watts = ChargeSession.power(battery)
        if let minutes = ChargeSession.remainingMinutes(soc: soc, powerW: watts) {
            return "剩余 " + ChargeSession.shortText(minutes)
        }
        return "剩余时间计算中"
    }
}
#endif
