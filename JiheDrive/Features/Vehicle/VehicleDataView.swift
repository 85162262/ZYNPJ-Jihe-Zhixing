import Combine
import SwiftUI

/// 首页的「车辆数据」入口卡。自带 1.5 秒刷新，避免把整个车辆页卷进定时器。
struct VehicleDataEntryCard: View {
    var action: () -> Void

    @State private var snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    init(action: @escaping () -> Void) {
        self.action = action
    }

    private var connected: Bool { snapshot.connectionState == .connected }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Theme.brand.opacity(0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: "speedometer")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("车辆数据")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.label)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    Circle()
                        .fill(connected ? Theme.green : Theme.tertiary)
                        .frame(width: 6, height: 6)
                    Text(connected ? "实时" : (snapshot.boundName == nil ? "未绑定" : "未连接"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.separator.opacity(0.45), lineWidth: 0.5)
            )
            .shadow(color: Theme.cardShadow, radius: 10, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
        .onReceive(timer) { _ in
            snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
        }
        .accessibilityLabel("车辆数据，OBD 模块、控制器、保护板")
    }

    private var subtitle: String {
        if connected {
            let frames = snapshot.totalFrames
            return "OBD 模块 · 控制器 · 保护板 · 已收 \(frames) 帧"
        }
        if snapshot.boundName == nil {
            return "OBD 模块 · 控制器 · 保护板 · 尚未绑定模块"
        }
        return "OBD 模块 · 控制器 · 保护板 · 点开可重新连接"
    }
}

/// 车辆数据：OBD 模块 / 控制器 / 保护板 三页。
///
/// 数据全部来自 `ZeehoOBDBleManager` 的 I6328A 485 透传链路：
/// - `0x59` 控制器帧 → 控制器页
/// - `0x49` / `0x51` 电池帧 → 保护板页
/// - `0x81` 仪表帧 → 里程、锁状态、表显车速
/// - `0x41` 续航帧 → 表显续航
struct VehicleDataView: View {
    enum DataTab: String, CaseIterable, Identifiable {
        case obd = "OBD模块"
        case controller = "控制器"
        case bms = "保护板"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss

    @State private var tab: DataTab = .obd
    @State private var snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
    @State private var state = ZeehoOBDBleManager.shared.currentVehicleState()

    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    tabBar
                    switch tab {
                    case .obd: obdPage
                    case .controller: controllerPage
                    case .bms: bmsPage
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 28)
                .padding(.top, 6)
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("车辆数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 15, weight: .semibold))
                }
            }
        }
        .onReceive(timer) { _ in
            snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
            state = ZeehoOBDBleManager.shared.currentVehicleState()
        }
    }

    // MARK: - 顶部分段

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(DataTab.allCases) { item in
                let selected = tab == item
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { tab = item }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 13, weight: selected ? .bold : .medium))
                        .foregroundStyle(selected ? Theme.label : Theme.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background {
                            if selected {
                                Capsule(style: .continuous)
                                    .fill(Theme.surface)
                                    .shadow(color: Theme.cardShadow, radius: 6, y: 2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(
            Capsule(style: .continuous)
                .fill(Theme.surfaceAlt)
        )
    }

    // MARK: - OBD 模块

    private var obdPage: some View {
        VStack(spacing: 14) {
            deviceCard
            group("实时车况") {
                grid([
                    Field(label: "车速", value: f1(state.motor?.speedRealKmh), unit: "km/h"),
                    Field(label: "行驶档", value: state.motor?.driveGear ?? "--"),
                    Field(label: "模式档", value: modeText),
                    Field(label: "运行态", value: runStateText),
                    Field(label: "电机主温", value: f1(state.motor?.controllerTempC), unit: "℃"),
                    Field(label: "母线功率", value: f0(state.motor?.busPowerW), unit: "W"),
                    Field(label: "电机转速", value: state.motor?.rpm.map { "\($0)" } ?? "--", unit: "rpm"),
                    Field(label: "转把开度", value: state.motor.map { "\($0.throttlePercent)" } ?? "--", unit: "%"),
                    Field(label: "辅温", value: f1(state.motor?.motorTempC), unit: "℃")
                ])
            }
            group("电池组") {
                grid([
                    Field(label: "电池 SOC", value: f1(bms?.soc), unit: "%"),
                    Field(label: "总压", value: f1(bms?.totalVoltage), unit: "V"),
                    Field(label: "电流", value: currentText, tint: currentTint),
                    Field(label: "电池温度", value: f1(bms?.batteryTemp), unit: "℃"),
                    Field(label: "充电状态", value: chargingText),
                    Field(label: "可用 SOC", value: f1(bms?.availableSoc), unit: "%"),
                    Field(label: "SoE", value: f1(bms?.soeWh), unit: "Wh")
                ])
            }
            group("里程与状态") {
                grid([
                    Field(label: "续航里程", value: rangeText, unit: "km"),
                    Field(label: "总里程", value: f1(state.dash?.totalDistanceKm), unit: "km"),
                    Field(label: "表显车速", value: f1(state.dash?.dashSpeedKmh), unit: "km/h"),
                    Field(label: "小计(原值)", value: state.dash.map { "\($0.tripRaw)" } ?? "--"),
                    Field(label: "龙头锁", value: lockText(state.dash?.steeringLock)),
                    Field(label: "整车锁", value: lockText(state.dash?.vehicleLock)),
                    Field(label: "坐垫锁", value: lockText(state.dash?.seatLock)),
                    Field(label: "巡航状态", value: (state.motor?.isCruise ?? false) ? "开启" : "关闭")
                ])
            }
            group("原始与诊断") {
                grid([
                    Field(label: "故障码", value: dtcText),
                    Field(label: "故障等级", value: "\(state.motor?.sysFaultLevel ?? 0)"),
                    Field(label: "矩阵版本", value: state.motor.map { "\($0.matrixVers)" } ?? "--"),
                    Field(label: "总帧数", value: "\(snapshot.totalFrames)"),
                    Field(label: "校验失败", value: "\(snapshot.sumFailures)"),
                    Field(label: "末帧地址", value: snapshot.lastAddr.map { String(format: "0x%02X", $0) } ?? "--")
                ])
            }
            if let error = snapshot.lastError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
            }
        }
    }

    private var deviceCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "dot.radiowaves.right")
                    .font(.system(size: 30))
                    .foregroundStyle(snapshot.connectionState == .connected ? Theme.green : Theme.tertiary)

                VStack(alignment: .leading, spacing: 3) {
                    Text(snapshot.boundName ?? "未绑定 OBD 模块")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                    Text(deviceSubtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)

                Button {
                    switch snapshot.connectionState {
                    case .connected: ZeehoOBDBleManager.shared.disconnectKeepingBinding()
                    case .unbound: ZeehoOBDBleManager.shared.startScan(showAll: false)
                    default: ZeehoOBDBleManager.shared.reconnectBound()
                    }
                } label: {
                    Text(deviceActionTitle)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(snapshot.connectionState == .connected ? .white : Theme.brand)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(
                            Capsule(style: .continuous)
                                .fill(snapshot.connectionState == .connected ? Theme.red : Theme.brand.opacity(0.12))
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)

            Divider().opacity(0.5)

            HStack(spacing: 0) {
                summary("车速", f1(state.motor?.speedRealKmh))
                summary("电量", bms?.soc.map { String(format: "%.0f%%", $0) } ?? "--")
                summary("档位", state.motor?.driveGear ?? "--")
                summary("续航", rangeValue.map { String(format: "%.0f km", $0) } ?? "--")
            }
            .padding(.vertical, 10)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5)
        )
        .shadow(color: Theme.cardShadow, radius: 10, y: 3)
    }

    private func summary(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.label)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 控制器

    private var controllerPage: some View {
        VStack(spacing: 14) {
            pageNote("来自控制器帧 0x59（\(frameAgeText(state.lastMotorAt))）", online: state.isMotorOnline(at: Date().timeIntervalSince1970))
            group("母线") {
                grid([
                    Field(label: "母线电压", value: f1(state.motor?.busVoltage), unit: "V"),
                    Field(label: "母线电流", value: f1(state.motor?.busCurrent), unit: "A"),
                    Field(label: "母线功率", value: f0(state.motor?.busPowerW), unit: "W", tint: (state.motor?.busPowerW ?? 0) < -1 ? Theme.green : Theme.label)
                ])
            }
            group("温度与转速") {
                grid([
                    Field(label: "控制器温度", value: f1(state.motor?.controllerTempC), unit: "℃", tint: tempTint(state.motor?.controllerTempC)),
                    Field(label: "电机温度", value: f1(state.motor?.motorTempC), unit: "℃", tint: tempTint(state.motor?.motorTempC)),
                    Field(label: "电机转速", value: state.motor?.rpm.map { "\($0)" } ?? "--", unit: "rpm"),
                    Field(label: "转把开度", value: state.motor.map { "\($0.throttlePercent)" } ?? "--", unit: "%"),
                    Field(label: "估算扭矩", value: f1(state.motor?.torqueNm), unit: "N·m")
                ])
            }
            group("挡位与开关") {
                grid([
                    Field(label: "行驶档", value: state.motor?.driveGear ?? "--"),
                    Field(label: "模式档", value: modeText),
                    Field(label: "运行态", value: runStateText),
                    Field(label: "脚撑", value: (state.motor?.sideStandDown ?? false) ? "放下" : "收起"),
                    Field(label: "巡航", value: (state.motor?.isCruise ?? false) ? "开启" : "关闭"),
                    Field(label: "ETCS", value: (state.motor?.etcsActive ?? false) ? "介入" : "待机"),
                    Field(label: "DAC", value: state.motor.map { $0.dacActive == 0 ? "关闭" : "开启(\($0.dacActive))" } ?? "--"),
                    Field(label: "EasyGo", value: (state.motor?.easyGo ?? false) ? "开启" : "关闭"),
                    Field(label: "解限速", value: (state.motor?.speedLimitUnlocked ?? false) ? "已解" : "未解")
                ])
            }
            group("限速与版本") {
                grid([
                    Field(label: "限速反馈", value: state.motor?.speedLimitFeedbackKmh.map { "\($0)" } ?? "--", unit: "km/h"),
                    Field(label: "巡航目标", value: f0(state.motor?.cruiseTargetSpeedKmh), unit: "km/h"),
                    Field(label: "矩阵版本", value: state.motor.map { "\($0.matrixVers)" } ?? "--"),
                    Field(label: "驾驶模式码", value: state.motor.map { "\($0.drivingMode3)" } ?? "--"),
                    Field(label: "故障等级", value: "\(state.motor?.sysFaultLevel ?? 0)", tint: (state.motor?.sysFaultLevel ?? 0) > 0 ? Theme.red : Theme.label)
                ])
            }
            group("故障码") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(dtcText)
                        .font(.system(size: 18, weight: .semibold, design: .monospaced))
                        .foregroundStyle((state.motor?.hasFault ?? false) ? Theme.red : Theme.label)
                    Text("原始字节 0x59[60..63]，[63] 已按低 4 bit 取 DTC")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
            }
        }
    }

    // MARK: - 保护板

    private var bmsPage: some View {
        VStack(spacing: 14) {
            pageNote("来自电池帧 0x49 / 0x51（\(frameAgeText(state.lastBmsAt))）", online: state.isBatteryOnline(at: Date().timeIntervalSince1970))
            group("电池包") {
                grid([
                    Field(label: "SOC", value: f1(bms?.soc), unit: "%"),
                    Field(label: "可用 SOC", value: f1(bms?.availableSoc), unit: "%"),
                    Field(label: "总压", value: f1(bms?.totalVoltage), unit: "V"),
                    Field(label: "电流", value: f1(bms?.current), unit: "A", tint: currentTint),
                    Field(label: "功率", value: f0(bms?.powerWh), unit: "W"),
                    Field(label: "SoE", value: f1(bms?.soeWh), unit: "Wh"),
                    Field(label: "电池温度", value: f1(bms?.batteryTemp), unit: "℃", tint: tempTint(bms?.batteryTemp)),
                    Field(label: "充电状态", value: chargingText),
                    Field(label: "来源帧", value: bms.map { String(format: "0x%02X", $0.sourceAddr) } ?? "--")
                ])
            }
            group("电芯与健康") {
                grid([
                    Field(label: "SOH", value: lithium?.sohPercent.map { "\($0)" } ?? "--", unit: "%"),
                    Field(label: "循环次数", value: lithium?.cycles.map { "\($0)" } ?? "--"),
                    Field(label: "电芯温度高", value: f1(lithium?.cellTempMaxC), unit: "℃", tint: tempTint(lithium?.cellTempMaxC)),
                    Field(label: "电芯温度低", value: f1(lithium?.cellTempMinC), unit: "℃"),
                    Field(label: "充电允许", value: (lithium?.allowCharge ?? false) ? "允许" : "禁止"),
                    Field(label: "放电禁令", value: (lithium?.batteryInhibit ?? false) ? "禁止" : "正常"),
                    Field(label: "充电状态码", value: lithium.map { "\($0.chargeState)" } ?? "--"),
                    Field(label: "平台代码", value: bms.map { "\($0.platformFb)" } ?? "--"),
                    Field(label: "容量代码", value: bms.map { "\($0.capacityFb)" } ?? "--")
                ])
            }
            group("厂家与诊断") {
                grid([
                    Field(label: "厂家代码", value: bms.map { "\($0.mfrCode)" } ?? "--"),
                    Field(label: "EBA", value: bms.map { "\($0.eba)" } ?? "--"),
                    Field(label: "EAE", value: bms.map { "\($0.eae)" } ?? "--"),
                    Field(label: "SK 状态", value: bms.map { "\($0.skSts)" } ?? "--"),
                    Field(label: "BMS 故障", value: lithium?.dtcHex ?? "--")
                ])
            }
            if bms == nil && lithium == nil {
                Text("还没有收到 0x49 / 0x51 帧。保护板数据要走 485 透传，先在「投屏 CarPlay」页绑定 OBD 模块并连上车。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
            }
        }
    }

    // MARK: - 组件

    private struct Field: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        var unit: String? = nil
        var tint: Color = Theme.label
    }

    private func grid(_ items: [Field]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(item.value)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(item.tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                        if let unit = item.unit {
                            Text(unit)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(Theme.tertiary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.separator.opacity(0.35), lineWidth: 0.5)
                )
            }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.secondary)
            content()
        }
    }

    private func pageNote(_ text: String, online: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(online ? Theme.green : Theme.tertiary)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Theme.tertiary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    // MARK: - 取值与文案

    private var bms: ZeehoBmsState? { state.bms }
    private var lithium: ZeehoLithiumBmsState? { state.lithiumBms }

    private var modeText: String {
        guard let mode = state.motor?.driveMode else { return "--" }
        return mode.description
    }

    private var runStateText: String {
        if state.motor?.sideStandDown == true { return "脚撑放下" }
        switch state.motor?.runState {
        case 2: return "驻车"
        case 3: return "可行"
        case 5: return "就绪"
        default: return "待机"
        }
    }

    private var chargingText: String {
        guard let bms else { return "--" }
        if bms.isCharging { return "充电中" }
        if let current = bms.current, current < -0.2 { return "回充" }
        return "未充电"
    }

    private var currentText: String {
        guard let bms, let current = bms.current else { return "--" }
        let unit = current < -0.2 ? "回充" : "放电"
        return "\(unit) \(String(format: "%.1f", abs(current)))"
    }

    private var currentTint: Color {
        guard let current = bms?.current else { return Theme.label }
        return current < -0.2 ? Theme.green : Theme.label
    }

    private var rangeValue: Double? {
        state.toTelemetry().effectiveRange()?.km
    }

    private var rangeText: String {
        guard let value = rangeValue else { return "--" }
        return String(format: "%.1f", value)
    }

    private var dtcText: String {
        guard let hex = state.motor?.dtcHex, !hex.isEmpty else { return "--" }
        return hex
    }

    private func lockText(_ locked: Bool?) -> String {
        guard let locked else { return "--" }
        return locked ? "已上锁" : "已解锁"
    }

    private var deviceSubtitle: String {
        let link: String
        switch snapshot.connectionState {
        case .connected: link = "整车透传 · 实时通讯"
        case .scanning: link = "正在扫描附近的 OBD 模块"
        case .connecting: link = "正在建立链路"
        case .disconnected: link = "已断开，点右侧重新连接"
        case .unbound: link = "还没绑定，点右侧扫描"
        }
        let age = frameAgeText(state.lastMotorAt)
        return "\(link) · \(age)"
    }

    private var deviceActionTitle: String {
        switch snapshot.connectionState {
        case .connected: "断开连接"
        case .unbound: "扫描连接"
        default: "重新连接"
        }
    }

    private func frameAgeText(_ timestamp: TimeInterval) -> String {
        guard timestamp > 0 else { return "暂无数据" }
        let age = Date().timeIntervalSince1970 - timestamp
        if age < 2 { return "刚刚" }
        if age < 60 { return "\(Int(age)) 秒前" }
        if age < 3600 { return "\(Int(age / 60)) 分钟前" }
        return "已离线"
    }

    private func tempTint(_ value: Double?) -> Color {
        guard let value else { return Theme.label }
        if value >= 80 { return Theme.red }
        if value >= 65 { return Theme.orange }
        return Theme.label
    }

    private func f0(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--" }
        return String(format: "%.0f", value)
    }

    private func f1(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--" }
        return String(format: "%.1f", value)
    }
}
