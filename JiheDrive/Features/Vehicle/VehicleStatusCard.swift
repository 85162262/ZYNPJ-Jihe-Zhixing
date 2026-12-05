import SwiftUI

/// 首页车辆总览卡：车型、状态、照片、胎压、电量、充电 HUD 与定位。
struct VehicleStatusCard: View {
    let vehicle: Vehicle
    let battery: BatteryInfo?
    let tire: TireReading?
    let address: String
    let photo: UIImage?
    let onOpenCharge: () -> Void

    private var charging: Bool { battery?.isLiveCharging == true }
    private var soc: Int { min(max(battery?.level ?? vehicle.soc, 0), 100) }
    private var ink: Color { charging ? .white : Theme.label }
    private var sub: Color { charging ? .white.opacity(0.68) : Theme.secondary }
    private var faint: Color { charging ? .white.opacity(0.42) : Theme.tertiary }
    private var neon: Color { Color(hex: 0x2BD4F2) }
    private var neonGreen: Color { Color(hex: 0x3DDC97) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header
            metrics
            progress
            if charging { chargeHUD }
            footer
        }
        .padding(14)
        .background(background)
        .overlay(border)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: charging ? neon.opacity(0.22) : Theme.cardShadow, radius: 16, x: 0, y: 6)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(vehicle.modelName?.isEmpty == false ? (vehicle.modelName ?? vehicle.name) : vehicle.name)
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    if charging {
                        Text("CHARGING")
                            .font(.system(size: 8, weight: .black, design: .monospaced))
                            .tracking(1.1)
                            .foregroundStyle(neonGreen)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(neonGreen.opacity(0.16)))
                            .overlay(Capsule().strokeBorder(neonGreen.opacity(0.55), lineWidth: 0.8))
                    }
                }
                HStack(spacing: 5) {
                    statusPill(vehicle.isOnline ? "在线" : "离线", tint: vehicle.isOnline ? Theme.green : Theme.orange)
                    if let open = vehicle.seat?.isOpen() {
                        statusPill(open ? "坐垫开" : "坐垫关", tint: open ? Theme.orange : Theme.brand)
                    } else {
                        statusPill("坐垫—", tint: faint)
                    }
                    statusPill(vehicle.isLocked ? "已锁" : "已开", tint: vehicle.isLocked ? Theme.brand : Theme.orange)
                }
            }
            Spacer(minLength: 0)
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 82, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(charging ? neon.opacity(0.45) : Theme.separator.opacity(0.35), lineWidth: 0.7))
            }
            Button(action: onOpenCharge) {
                HStack(spacing: 3) {
                    Image(systemName: "bolt.fill")
                    Text("充电")
                }
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(charging ? Color.white : Theme.brand)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background {
                    Capsule().fill(charging ? Color.white.opacity(0.14) : Theme.brand.opacity(0.10))
                }
                .overlay(Capsule().strokeBorder(charging ? Color.white.opacity(0.35) : Theme.brand.opacity(0.22), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
        }
    }

    private func statusPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(charging ? Color.white.opacity(0.9) : tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background {
                Capsule().fill(charging ? Color.white.opacity(0.10) : tint.opacity(0.10))
            }
    }

    private var metrics: some View {
        HStack(spacing: 0) {
            tireMetric(title: "前胎", bar: tire?.frontBar ?? vehicle.tireFrontKpa.map { $0 / 100 },
                       temp: tire?.frontTemp)
            divider
            batteryMetric
            divider
            tireMetric(title: "后胎", bar: tire?.rearBar ?? vehicle.tireRearKpa.map { $0 / 100 },
                       temp: tire?.rearTemp)
        }
        .padding(.vertical, 2)
    }

    private func tireMetric(title: String, bar: Double?, temp: Double?) -> some View {
        VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(bar.map { String(format: "%.1f", $0) } ?? "—")
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundStyle(ink)
                    .monospacedDigit()
                Text("bar")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(sub)
            }
            Text(temp.map { "\(title) · \(Int($0.rounded()))°C" } ?? "\(title) · 温度—")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(faint)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var batteryMetric: some View {
        VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(soc)")
                    .font(.system(size: 19, weight: .heavy, design: .rounded))
                    .foregroundStyle(charging ? neonGreen : Theme.green)
                    .monospacedDigit()
                Text("%")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(sub)
            }
            Text("续航 \(battery?.rangeKm ?? vehicle.rangeKm) km")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(faint)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var divider: some View {
        Rectangle()
            .fill(faint.opacity(0.35))
            .frame(width: 0.6, height: 28)
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(faint.opacity(0.18))
                    Capsule()
                        .fill(charging
                              ? AnyShapeStyle(LinearGradient(colors: [neon, neonGreen], startPoint: .leading, endPoint: .trailing))
                              : AnyShapeStyle(soc <= 20 ? Theme.orange : Theme.green))
                        .frame(width: max(0, geo.size.width * CGFloat(soc) / 100))
                }
            }
            .frame(height: 5)
            HStack {
                Text("电池电压 " + voltageText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(sub)
                Spacer(minLength: 0)
                Text("电量 \(soc)%")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(sub)
            }
        }
    }

    private var voltageText: String {
        let value = battery?.voltage ?? vehicle.voltage ?? 0
        return value > 0 ? String(format: "%.1f V", value) : "—"
    }

    private var chargeHUD: some View {
        HStack(spacing: 0) {
            hudMetric(title: "充电功率", value: powerText, tint: neon)
            Rectangle().fill(Color.white.opacity(0.16)).frame(width: 0.6, height: 30)
            hudMetric(title: "剩余时间", value: remainingText, tint: neonGreen)
            Rectangle().fill(Color.white.opacity(0.16)).frame(width: 0.6, height: 30)
            hudMetric(title: "SOC", value: "\(soc)%", tint: .white)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.20))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(neon.opacity(0.22), lineWidth: 0.7))
        }
    }

    private func hudMetric(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .heavy, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(title)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(charging ? neon : Theme.brand)
            Text(address)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(charging ? Color.white.opacity(0.62) : Theme.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var powerText: String {
        if let power = battery?.power, power > 0 {
            return power >= 1000 ? String(format: "%.1f kW", power / 1000) : String(format: "%.0f W", power)
        }
        if let voltage = battery?.voltage, let current = battery?.current, voltage > 0, current > 0.2 {
            let watts = voltage * current
            return watts >= 1000 ? String(format: "%.1f kW", watts / 1000) : String(format: "%.0f W", watts)
        }
        return "—"
    }

    /// 真正“充满还需要多久”。chargeTimeString 是服务端的“已充电时长”，不能拿来当剩余时间。
    private var remainingText: String {
        guard soc < 100 else { return "已充满" }
        let watts = ChargeSession.power(battery)
        if let minutes = ChargeSession.remainingMinutes(soc: soc, powerW: watts) {
            return ChargeSession.shortText(minutes)
        }
        return "计算中"
    }

    @ViewBuilder
    private var background: some View {
        if charging {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: 0x06101F), Color(hex: 0x0A2430), Color(hex: 0x071B2A)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(colors: [neon.opacity(0.18), .clear], center: .topLeading, startRadius: 0, endRadius: 180)
                RadialGradient(colors: [neonGreen.opacity(0.14), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 200)
            }
        } else {
            Theme.surface
        }
    }

    @ViewBuilder
    private var border: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(
                charging
                    ? AnyShapeStyle(LinearGradient(colors: [neon.opacity(0.85), neonGreen.opacity(0.75), neon.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    : AnyShapeStyle(Theme.separator.opacity(0.45)),
                lineWidth: charging ? 1.1 : 0.5
            )
    }
}
