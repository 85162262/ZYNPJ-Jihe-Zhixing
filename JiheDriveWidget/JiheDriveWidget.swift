import AppIntents
import SwiftUI
import WidgetKit
import UIKit

struct WidgetEntry: TimelineEntry {
    let date: Date
    let snap: WidgetSnap

    static func from(_ snap: WidgetSnap) -> WidgetEntry {
        WidgetEntry(date: Date(), snap: snap)
    }
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetEntry {
        .from(sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
        if context.isPreview {
            completion(.from(sample))
            return
        }
        completion(.from(matchingSelected(WidgetSnapshot.read() ?? WidgetSnap())))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
        Task {
            let disk = WidgetSnapshot.read() ?? WidgetSnap()
            let live = await WidgetLiveSync.refresh()
            var snap = Self.mergeVehicle(primary: live, fallback: disk)
            snap.pointsToday = max(snap.pointsToday, live.pointsToday, live.todaySignScore)
            let selected = matchingSelected(snap)
            if selected.charging, selected.powerW > 30 {
                // 充电中：预生成每分钟一条时间线，电量/剩余时间/电量/电费逐分钟走，
                // 不依赖系统刷新配额，桌面看起来就是实时的。
                let entries = Self.chargingEntries(base: selected, minutes: 20)
                let refreshAt = Date().addingTimeInterval(60 * Double(entries.count))
                completion(Timeline(entries: entries, policy: .after(refreshAt)))
            } else {
                let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date())
                    ?? Date().addingTimeInterval(900)
                completion(Timeline(entries: [.from(selected)], policy: .after(next)))
            }
        }
    }

    /// 充电中的预测时间线：按当前 SOC 斜率推进，功率按最新读数保持
    private static func chargingEntries(base: WidgetSnap, minutes: Int) -> [WidgetEntry] {
        var entries: [WidgetEntry] = []
        let price = ChargeSession.price()
        let remainBase = base.chargeRemainMin
        let rate = remainBase > 0 ? Double(100 - base.soc) / Double(remainBase) : 0
        var socValue = Double(base.soc)
        var energy = base.sessionKWh
        let start = Date()
        for minute in 0...max(0, minutes - 1) {
            var snap = base
            if minute == 0 {
                snap.soc = base.soc
            } else {
                socValue = min(99, socValue + rate)
                snap.soc = max(base.soc, Int(socValue.rounded()))
                snap.chargeRemainMin = max(0, remainBase - minute)
                energy += base.powerW / 1000 / 60
                snap.sessionKWh = energy
                snap.sessionCost = energy * price
            }
            snap.charging = true
            entries.append(
                WidgetEntry(date: start.addingTimeInterval(Double(minute) * 60), snap: snap)
            )
        }
        return entries
    }

    private func matchingSelected(_ snap: WidgetSnap) -> WidgetSnap {
        guard let wanted = WidgetSnapshot.selectedVin(), !wanted.isEmpty else { return snap }
        if WidgetSnapshot.sameVin(snap.vin, wanted), Self.hasVehicle(snap) { return snap }
        if let per = WidgetSnapshot.readVin(wanted), Self.hasVehicle(per) {
            var next = per
            next.pointsTotal = max(next.pointsTotal, snap.pointsTotal)
            next.pointsToday = max(next.pointsToday, snap.pointsToday, snap.todaySignScore)
            next.signedToday = next.signedToday || snap.signedToday
            next.communityDone = next.communityDone || snap.communityDone
            next.continueDays = max(next.continueDays, snap.continueDays)
            return next
        }
        return snap
    }

    private static func hasVehicle(_ snap: WidgetSnap) -> Bool {
        snap.soc > 0 || snap.rangeKm > 0 || !snap.name.isEmpty
    }

    private static func mergeVehicle(primary: WidgetSnap, fallback: WidgetSnap) -> WidgetSnap {
        var snap = primary
        if snap.vin.isEmpty { snap.vin = fallback.vin }
        if WidgetSnapshot.sameVin(snap.vin, fallback.vin) {
            WidgetSnapshot.fillMissingVehicle(&snap, from: fallback)
        }
        if snap.pointsTotal <= 0 { snap.pointsTotal = fallback.pointsTotal }
        if snap.pointsToday <= 0 {
            snap.pointsToday = max(fallback.pointsToday, fallback.todaySignScore)
        }
        return snap
    }

    /// 预览用，对齐 Scriptable 参考图
    private var sample: WidgetSnap {
        var snap = WidgetSnap()
        snap.loggedIn = true
        snap.name = "未绑定"
        snap.soc = 57
        snap.rangeKm = 62
        snap.charging = false
        snap.todayKm = 0
        snap.todayMin = 0
        snap.accel = 0
        snap.brake = 0
        snap.maxSpeed = 0
        snap.pointsTotal = 7102
        snap.pointsToday = 1
        snap.continueDays = 8
        snap.signedToday = false
        snap.communityDone = false
        snap.locked = true
        snap.lotteryLeft = 22
        snap.lotteryText = "盲盒22天"
        snap.tireText = "2.0bar 6°C"
        snap.tireBound = true
        snap.updatedAt = Date().timeIntervalSince1970
        return snap
    }
}

struct JiheDriveWidgetEntryView: View {
    var entry: WidgetEntry
    @Environment(\.widgetFamily) private var family

    private var snap: WidgetSnap { entry.snap }

    var body: some View {
        Group {
            switch family {
            case .systemSmall: small
            case .systemLarge: large
            default: medium
            }
        }
        .widgetContainerBackgroundCompat { widgetBackground }
    }

    // MARK: - Medium：充电中优先展示充电看板

    private var medium: some View {
        Group {
            if snap.charging { chargingMedium } else { mediumContent }
        }
    }

    private var mediumContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(snap.name.isEmpty ? "今日骑行" : snap.name)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color(hex: 0x0F172A))
                        .lineLimit(1)
                    Text("\(fmtKm(snap.todayKm)) km · \(snap.todayMin) min")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(hex: 0x94A3B8))
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                pointsCorner
            }

            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("\(snap.soc)%")
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(hex: 0x0F172A))
                            .monospacedDigit()
                        Text("\(snap.rangeKm) km")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color(hex: 0x64748B))
                            .monospacedDigit()
                    }
                    progress
                        .frame(maxWidth: 128)
                    Text("\(snap.charging ? "充电中" : "未充电") · \(seatStatusText)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(hex: 0x94A3B8))
                    Spacer(minLength: 4)
                    controlBar
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 4) {
                    vehicleImage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if !tireLabel.isEmpty {
                        Text(tireLabel)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color(hex: 0x94A3B8))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .frame(width: 168)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    // MARK: - Small

    private var small: some View {
        Group {
            if snap.charging { chargingSmall } else { smallContent }
        }
    }

    private var smallContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            headerRow(titleSize: 12, compact: true)
            Text(todayRideLine)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(hex: 0x6B7280))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(snap.soc)")
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                Text("%")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x9AA4B2))
                Text("\(snap.rangeKm) km")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: 0x6B7280))
            }
            progress
            controlBar
                .padding(.top, 6)
            Spacer(minLength: 0)
            HStack {
                Text("今日 +\(snap.displayTodayPoints)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(hex: 0x16A34A))
                Spacer(minLength: 0)
                Text(lotteryPillText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xB45309))
            }
        }
        .padding(12)
    }

    // MARK: - Large

    private var large: some View {
        Group {
            if snap.charging { chargingLarge } else { largeContent }
        }
    }

    private var largeContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerRow(titleSize: 15)

            HStack(alignment: .firstTextBaseline) {
                Text(todayRideLine)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x0F172A))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                pointsInline
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(snap.soc)")
                            .font(.system(size: 32, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                        Text("%")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x9AA4B2))
                        Text("\(snap.rangeKm) km")
                            .font(.system(size: 13))
                            .foregroundStyle(Color(hex: 0x6B7280))
                    }
                    progress
                    Text("\(snap.charging ? "充电中" : "未充电") · \(seatStatusText)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(hex: 0x94A3B8))
                    controlBar
                        .padding(.top, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 4) {
                    vehicleImage
                        .frame(maxWidth: .infinity, maxHeight: 120)
                    if !tireLabel.isEmpty {
                        Text("胎压 \(tireLabel)")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(hex: 0x9AA4B2))
                    }
                }
                .frame(width: 168)
            }
            .frame(maxHeight: .infinity)

            HStack {
                Text(snap.locked ? "已关锁" : "未关锁")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(snap.locked ? Color(hex: 0x166534) : Color(hex: 0xB45309))
                Text(seatStatusText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(snap.seatOpen == true ? Color(hex: 0xEA580C) : Color(hex: 0x64748B))
                Spacer()
                Text(snap.online ? "在线" : "离线")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: 0x94A3B8))
            }
        }
        .padding(16)
    }

    // MARK: - 充电看板

    private var chargingMedium: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(hex: 0x3DDC97))
                Text(snap.name.isEmpty ? "爱车" : snap.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("充电中")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(Color(hex: 0x06101F))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color(hex: 0x3DDC97)))
                Spacer(minLength: 4)
                Text(chargeUpdatedText)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .monospacedDigit()
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(snap.soc)")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text("%")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
                    .offset(y: -2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(powerText)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: 0x3DDC97))
                        .monospacedDigit()
                    Text("剩余 \(remainText)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.2f 度", snap.sessionKWh))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                    Text(String(format: "≈ %.2f 元", snap.sessionCost))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x3DDC97))
                        .monospacedDigit()
                }
            }

            chargingProgress

            HStack(spacing: 6) {
                Text("本次充电")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                Spacer(minLength: 0)
                Text("本月 \(snap.monthChargeCount) 次 · \(String(format: "%.2f", snap.monthChargeKWh)) 度 · \(String(format: "%.2f", snap.monthChargeCost)) 元")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var chargingSmall: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(hex: 0x3DDC97))
                Text("充电中")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(Color(hex: 0x3DDC97))
                Spacer(minLength: 0)
                Text(remainText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(snap.soc)")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text("%")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 0)
            }
            chargingProgress
            HStack(spacing: 4) {
                Text(powerText)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(hex: 0x3DDC97))
                    .monospacedDigit()
                Spacer(minLength: 0)
                Text(String(format: "%.2f 度", snap.sessionKWh))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
            }
            HStack(spacing: 4) {
                Text("本次")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.45))
                Spacer(minLength: 0)
                Text(String(format: "≈ %.2f 元", snap.sessionCost))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x3DDC97))
                    .monospacedDigit()
            }
        }
        .padding(12)
    }

    private var chargingLarge: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "bolt.car.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color(hex: 0x3DDC97))
                Text(snap.name.isEmpty ? "爱车" : snap.name)
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(.white)
                Text("充电中")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(Color(hex: 0x06101F))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color(hex: 0x3DDC97)))
                Spacer(minLength: 4)
                Text(chargeUpdatedText)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(snap.soc)")
                            .font(.system(size: 40, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                        Text("%")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white.opacity(0.55))
                        Text("剩余 \(remainText)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                    chargingProgress
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                vehicleImage
                    .frame(width: 150, height: 90)
            }

            HStack(spacing: 0) {
                chargeMetric("功率", powerText, Color(hex: 0x3DDC97))
                chargeDivider
                chargeMetric("本次已充", String(format: "%.2f 度", snap.sessionKWh), .white)
                chargeDivider
                chargeMetric("本次电费", String(format: "≈ %.2f 元", snap.sessionCost), Color(hex: 0x3DDC97))
            }

            HStack {
                Text("本月充电 \(snap.monthChargeCount) 次")
                Text(String(format: "%.2f 度", snap.monthChargeKWh))
                Text(String(format: "%.2f 元", snap.monthChargeCost))
                Spacer(minLength: 0)
                Text(snap.rangeKm > 0 ? "续航 \(snap.rangeKm) km" : "")
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.55))
        }
        .padding(16)
    }

    private func chargeMetric(_ title: String, _ value: String, _ tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity)
    }

    private var chargeDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(width: 0.6, height: 26)
    }

    private var chargingProgress: some View {
        GeometryReader { geo in
            let width = geo.size.width * CGFloat(min(100, max(0, snap.soc))) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                if width > 0 {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: 0x2BD4F2), Color(hex: 0x3DDC97)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: width)
                }
            }
        }
        .frame(height: 7)
    }

    private var powerText: String {
        guard snap.powerW > 1 else { return "— W" }
        if snap.powerW >= 1000 {
            return String(format: "%.2f kW", snap.powerW / 1000)
        }
        return String(format: "%.0f W", snap.powerW)
    }

    private var remainText: String {
        if snap.soc >= 100 { return "已充满" }
        guard snap.chargeRemainMin > 0 else { return "计算中" }
        return ChargeSession.shortText(snap.chargeRemainMin)
    }

    private var chargeUpdatedText: String {
        let stamp = snap.chargeUpdatedAt > 0 ? snap.chargeUpdatedAt : snap.updatedAt
        guard stamp > 0 else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: stamp)) + " 更新"
    }

    // MARK: - Pieces

    private var todayRideLine: String {
        if snap.todayKm > 0.01 || snap.todayMin > 0 || snap.maxSpeed > 0 {
            return "今日骑行 \(todayRideData)"
        }
        return "今日暂无骑行"
    }

    private var todayRideData: String {
        if snap.todayKm > 0.01 || snap.todayMin > 0 || snap.maxSpeed > 0 {
            return "\(fmtKm(snap.todayKm)) km · \(durationLabel(snap.todayMin)) · \(snap.maxSpeed) km/h"
        }
        return "暂无骑行"
    }

    private func fmtKm(_ value: Double) -> String {
        if value >= 100 { return String(Int(value.rounded())) }
        return String(format: "%.1f", value)
    }

    /// 右上角两行：社区/签到/时间，下面积分数据
    private var pointsCorner: some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 5) {
                pill(
                    snap.communityDone ? "社区已做" : "社区未做",
                    bg: snap.communityDone ? Color(hex: 0xDCFCE7) : Color(hex: 0xFFEDD5),
                    fg: snap.communityDone ? Color(hex: 0x166534) : Color(hex: 0xC2410C)
                )
                signPill
                Text(timeText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(hex: 0x94A3B8))
                    .monospacedDigit()
            }
            HStack(spacing: 5) {
                Text("积分 \(snap.pointsTotal > 0 ? "\(snap.pointsTotal)" : "--")")
                    .foregroundStyle(Color(hex: 0x0F172A))
                Text("今日 +\(snap.displayTodayPoints)")
                    .foregroundStyle(Color(hex: 0x16A34A))
                Text("连签 \(snap.continueDays)天")
                    .foregroundStyle(Color(hex: 0x3B82F6))
            }
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }

    private var signPill: some View {
        Text(snap.signedToday ? "已签" : "未签")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(snap.signedToday ? Color(hex: 0x166534) : Color(hex: 0xE11D48))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(snap.signedToday ? Color(hex: 0xDCFCE7) : Color(hex: 0xFFE4E6))
            )
    }

    private func durationLabel(_ minutes: Int) -> String {
        if minutes >= 60 {
            let hours = minutes / 60
            let rest = minutes % 60
            return rest == 0 ? "\(hours)h" : "\(hours)h\(rest)m"
        }
        return "\(minutes) min"
    }

    private func headerRow(titleSize: CGFloat, compact: Bool = false) -> some View {
        HStack(spacing: compact ? 4 : 5) {
            Text("极核")
                .font(.system(size: titleSize, weight: .heavy))
                .foregroundStyle(Color(hex: 0x0F172A))
            Spacer(minLength: 0)
            if !compact {
                pill(
                    snap.communityDone ? "社区已做" : "社区未做",
                    bg: snap.communityDone ? Color(hex: 0xDCFCE7) : Color(hex: 0xFFEDD5),
                    fg: snap.communityDone ? Color(hex: 0x166534) : Color(hex: 0xC2410C)
                )
            }
            pill(
                lotteryPillText,
                bg: Color(hex: 0xFEF3C7),
                fg: Color(hex: 0xB45309)
            )
            pill(
                snap.signedToday ? "已签" : "未签",
                bg: snap.signedToday ? Color(hex: 0xDCFCE7) : Color(hex: 0xFEE2E2),
                fg: snap.signedToday ? Color(hex: 0x166534) : Color(hex: 0x991B1B)
            )
            if !compact {
                Text(timeText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(hex: 0x9AA4B2))
                    .monospacedDigit()
            }
        }
        .minimumScaleFactor(0.75)
    }

    private var pointsInline: some View {
        HStack(spacing: 0) {
            Text("总积分 \(snap.pointsTotal > 0 ? "\(snap.pointsTotal)" : "--")")
                .foregroundStyle(Color(hex: 0x0F172A))
            Text(" · 今日积分 +\(snap.displayTodayPoints)")
                .foregroundStyle(Color(hex: 0x10B981))
            Text(" · 连签 \(snap.continueDays)天")
                .foregroundStyle(Color(hex: 0x3B82F6))
        }
        .font(.system(size: 9, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var tireLabel: String {
        if snap.tireBound, !snap.tireText.isEmpty { return snap.tireText }
        return ""
    }

    private var lotteryPillText: String {
        if snap.lotteryLeft == 0 || snap.lotteryClaimed {
            if snap.lotteryText.contains("盲盒") { return snap.lotteryText }
            return snap.lotteryClaimed ? "盲盒已领" : "盲盒可抽"
        }
        if !snap.lotteryText.isEmpty { return snap.lotteryText }
        return "盲盒\(snap.lotteryLeft)天"
    }

    /// 真实坐垫状态：nil 代表云端没给或已过期，不拿按钮当状态
    private var seatStatusText: String {
        guard let open = snap.seatOpen else { return "坐垫未知" }
        return open ? "坐垫已开" : "坐垫已关"
    }

    private var progress: some View {
        GeometryReader { geo in
            let width = snap.soc <= 0
                ? 0
                : geo.size.width * CGFloat(min(100, snap.soc)) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: 0xE5E7EB))
                if width > 0 {
                    Capsule()
                        .fill(Color(hex: 0x22C55E))
                        .frame(width: width)
                }
            }
        }
        .frame(height: 7)
    }

    private var controlBar: some View {
        HStack(spacing: 14) {
            controlButton(
                intent: WidgetLockIntent(),
                symbol: snap.locked ? "lock.fill" : "lock.open.fill",
                tint: snap.locked ? Color(hex: 0x0F172A) : Color(hex: 0xEA580C),
                label: snap.locked ? "已锁车" : "已开锁"
            )
            controlButton(
                intent: WidgetCushionIntent(),
                symbol: "carseat.right.fill",
                tint: snap.seatOpen == true ? Color(hex: 0xEA580C) : Color(hex: 0x334155),
                label: "\(seatStatusText)，点击解锁坐垫",
                badge: snap.seatOpen == true ? Color(hex: 0xEA580C)
                    : (snap.seatOpen == false ? Color(hex: 0x166534) : nil)
            )
            controlButton(
                intent: WidgetFindIntent(),
                symbol: "light.beacon.max.fill",
                tint: Color(hex: 0x2563EB),
                label: "寻车"
            )
        }
    }

    @ViewBuilder
    private func controlButton<I: AppIntent>(
        intent: I,
        symbol: String,
        tint: Color,
        label: String,
        badge: Color? = nil
    ) -> some View {
        if #available(iOS 17.0, *) {
            Button(intent: intent) {
                controlGlyph(symbol: symbol, tint: tint, label: label, badge: badge)
            }
            .buttonStyle(.plain)
        } else {
            // iOS 16 的小组件不支持交互按钮，只能展示状态图标
            controlGlyph(symbol: symbol, tint: tint, label: label, badge: badge)
        }
    }

    private func controlGlyph(symbol: String, tint: Color, label: String, badge: Color?) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Circle()
                        .fill(badge)
                        .frame(width: 6, height: 6)
                        .offset(x: 1, y: 1)
                }
            }
            .contentShape(Rectangle())
            .accessibilityLabel(label)
    }

    private var vehicleImage: some View {
        Group {
            if let image = WidgetSnapshot.displayImage(vin: snap.vin.isEmpty ? nil : snap.vin) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "scooter")
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(Color(hex: 0x94A3B8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .id(snap.vin)
    }

    private func pill(_ text: String, bg: Color, fg: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(bg))
            .lineLimit(1)
    }

    private var timeText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date())
    }

    @ViewBuilder
    private var widgetBackground: some View {
        if snap.charging {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: 0x06101F), Color(hex: 0x0A2430), Color(hex: 0x071B2A)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(hex: 0x2BD4F2).opacity(0.16), .clear],
                    center: .topTrailing,
                    startRadius: 0,
                    endRadius: 180
                )
            }
        } else {
            LinearGradient(
                colors: [Color(hex: 0xEAF2FF), Color.white],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

private extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

@main
struct JiheDriveWidgetBundle: WidgetBundle {
    var body: some Widget {
        // 只保留锁屏 / 灵动岛实时活动。桌面小组件依赖 App Group，
        // 而免费证书与共享证书普遍没有该权限，会导致整个扩展装不上，
        // 所以这里不再注册桌面小组件，锁定用实时活动展示充电信息。
        ChargeLiveActivity()
    }
}

struct JiheDriveHomeWidget: Widget {
    let kind = "JiheDriveWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SnapshotProvider()) { entry in
            JiheDriveWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("极核 CarPlay")
        .description("充电实时看板：电量、功率、剩余充满时间、本次电量与电费")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
