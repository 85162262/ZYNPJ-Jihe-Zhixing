import MapKit
import SwiftUI
import UIKit

/// 充电中心：本月统计 / 电价 / 完成提醒 + Bark / 附近充电桩。
struct ChargeCenterView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = ChargeCenterStore.shared
    let vehicle: Vehicle

    @State private var stations: [ChargerStation] = []
    @State private var category: ChargerCategory = .all
    @State private var radius = 3000
    @State private var loading = false
    @State private var loadError: String?
    @State private var keyDraft = ChargeCenterStore.amapKey()
    @State private var region: MKCoordinateRegion

    init(vehicle: Vehicle) {
        self.vehicle = vehicle
        let center = vehicle.coordinate ?? Coordinate(latitude: 28.1941, longitude: 112.9823)
        _region = State(initialValue: MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
            span: MKCoordinateSpan(latitudeDelta: 0.045, longitudeDelta: 0.045)
        ))
    }

    private var battery: BatteryInfo? { model.liveBatteryOfSelected }
    private var stats: ChargeCenterStore.MonthStats { store.monthlyStats(battery: battery) }
    private var charging: Bool { battery?.isLiveCharging == true }
    private var filtered: [ChargerStation] { stations.filter { category.matches($0) } }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    statsCard
                    settingsCard
                    nearbyCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("充电中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear {
            store.ingest(battery: battery, vin: vehicle.vinNo)
            Task { await loadStations() }
        }
        .task {
            // 充电中心停留时保持实时：15 秒拉一次电池，本月充电/本次电量跟着跳
            while !Task.isCancelled {
                let charging = model.liveBatteryOfSelected?.isLiveCharging == true
                try? await Task.sleep(nanoseconds: UInt64(charging ? 15 : 60) * 1_000_000_000)
                guard !Task.isCancelled else { break }
                if charging {
                    await model.loadBattery(vin: vehicle.vinNo, quiet: true)
                }
                store.ingest(battery: model.liveBatteryOfSelected, vin: vehicle.vinNo)
            }
        }
    }

    // MARK: - 统计

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("本月充电")
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(charging ? .white : Theme.label)
                if charging {
                    Text("CHARGING")
                        .font(.system(size: 8, weight: .black, design: .monospaced))
                        .tracking(1)
                        .foregroundStyle(Color(hex: 0x3DDC97))
                }
                Spacer(minLength: 0)
                Text(stats.source)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(charging ? .white.opacity(0.55) : Theme.tertiary)
            }

            HStack(spacing: 0) {
                statMetric(value: "\(stats.count)", unit: "次", label: "充电次数", ink: charging ? .white : Theme.label)
                statDivider
                statMetric(value: String(format: "%.1f", stats.kWh), unit: "度", label: "充入电量", ink: charging ? .white : Theme.label)
                statDivider
                statMetric(value: String(format: "%.1f", stats.cost), unit: "元", label: "估算电费", ink: charging ? Color(hex: 0x3DDC97) : Theme.green)
            }

            if charging {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.fill").foregroundStyle(Color(hex: 0x2BD4F2))
                        Text("正在充电 · \(battery?.level ?? vehicle.soc)%")
                        Spacer(minLength: 0)
                        Text(chargeRemainText)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))

                    HStack(spacing: 8) {
                        Text(String(format: "本次已充 %.2f 度", store.currentEnergy))
                        Text(String(format: "≈ %.2f 元", store.currentCost))
                        Spacer(minLength: 0)
                        Text("按实时功率累计")
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                }
            }

            HStack(spacing: 8) {
                Text("电价")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(charging ? .white.opacity(0.65) : Theme.secondary)
                TextField("0.60", value: $store.pricePerKWh, format: .number.precision(.fractionLength(2)))
                    .keyboardType(.decimalPad)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(charging ? .white : Theme.label)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(charging ? Color.white.opacity(0.10) : Theme.surfaceAlt)
                    }
                Text("元 / 度")
                    .font(.system(size: 10))
                    .foregroundStyle(charging ? .white.opacity(0.55) : Theme.tertiary)
                Spacer(minLength: 0)
                Text("电费为估算值")
                    .font(.system(size: 9.5))
                    .foregroundStyle(charging ? .white.opacity(0.42) : Theme.tertiary)
            }
        }
        .padding(16)
        .background {
            if charging {
                ZStack {
                    LinearGradient(colors: [Color(hex: 0x06101F), Color(hex: 0x0A2631)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [Color(hex: 0x2BD4F2).opacity(0.16), .clear], center: .topTrailing, startRadius: 0, endRadius: 180)
                }
            } else {
                Theme.surface
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(charging ? Color(hex: 0x2BD4F2).opacity(0.5) : Theme.separator.opacity(0.4), lineWidth: charging ? 1 : 0.5)
        }
    }

    private func statMetric(value: String, unit: String, label: String, ink: Color) -> some View {
        VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(ink)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(unit)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(charging ? .white.opacity(0.55) : Theme.tertiary)
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(charging ? .white.opacity(0.55) : Theme.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(charging ? Color.white.opacity(0.14) : Theme.separator.opacity(0.6))
            .frame(width: 0.6, height: 30)
    }

    private var chargeRemainText: String {
        let soc = battery?.level ?? vehicle.soc
        if soc >= 100 { return "已充满" }
        let watts = ChargeSession.power(battery)
        if let minutes = ChargeSession.remainingMinutes(soc: soc, powerW: watts, state: store.session) {
            return "剩余 " + ChargeSession.shortText(minutes)
        }
        return "剩余时间计算中"
    }

    // MARK: - 提醒设置

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("充电完成提醒", systemImage: "bell.badge.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.label)

            Toggle("系统通知", isOn: Binding(
                get: { store.notifyEnabled },
                set: { store.setNotify($0) }
            ))
            .font(.system(size: 13, weight: .medium))
            .tint(Theme.green)

            Text("充电中会保持轮询；检测到“充电中 → 非充电”且电量 ≥ 95% 时提醒。")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.tertiary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Bark 推送地址（可选）")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                TextField("https://api.day.app/你的Key", text: $store.barkURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(10)
                    .background {
                        RoundedRectangle(cornerRadius: 10).fill(Theme.surfaceAlt)
                    }
                HStack {
                    Button("发送测试") { store.sendTest() }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.bordered)
                    if let message = store.lastBarkMessage {
                        Text(message)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.tertiary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5)
        }
    }

    // MARK: - 附近充电桩

    private var nearbyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("附近充电桩", systemImage: "ev.charger.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.label)
                Spacer(minLength: 0)
                Button {
                    Task { await loadStations() }
                } label: {
                    if loading { ProgressView().scaleEffect(0.8) }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(loading)
            }

            Picker("搜索范围", selection: $radius) {
                Text("1 km").tag(1000)
                Text("3 km").tag(3000)
                Text("5 km").tag(5000)
            }
            .pickerStyle(.segmented)
            .onChange(of: radius) { _ in Task { await loadStations() } }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(ChargerCategory.allCases) { item in
                        Button {
                            category = item
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(category == item ? .white : Theme.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background {
                                    Capsule().fill(category == item ? Theme.brand : Theme.surfaceAlt)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            mapPanel

            if let loadError {
                Text(loadError)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !loading && filtered.isEmpty {
                Text(stations.isEmpty ? "附近没有搜索到充电站" : "当前分类下没有匹配站点，试试「全部」")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
            } else {
                VStack(spacing: 10) {
                    ForEach(filtered) { station in
                        stationRow(station)
                    }
                }
            }

            DisclosureGroup("高德 Key（可选）") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("留空使用内置 Key。若周边列表报 Key 不可用，可填入自己的高德 Web 服务 Key。一键跳高德不需要 Key。")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.tertiary)
                    TextField("高德 Web 服务 Key", text: $keyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 11, design: .monospaced))
                        .padding(9)
                        .background { RoundedRectangle(cornerRadius: 9).fill(Theme.surfaceAlt) }
                    Button("保存并重新搜索") {
                        ChargeCenterStore.saveAmapKey(keyDraft)
                        Task { await loadStations() }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.bordered)
                }
                .padding(.top, 6)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.secondary)
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5)
        }
    }

    private var mapPanel: some View {
        ZStack(alignment: .topLeading) {
            Map(coordinateRegion: $region, annotationItems: Array(filtered.prefix(40))) { station in
                MapMarker(
                    coordinate: CLLocationCoordinate2D(latitude: station.latitude, longitude: station.longitude),
                    tint: Theme.brand
                )
            }
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text("\(filtered.count) 个站点")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.label)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(.ultraThinMaterial))
                .padding(9)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.separator.opacity(0.35), lineWidth: 0.5)
        }
    }

    private func stationRow(_ station: ChargerStation) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                focus(station)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(station.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.label)
                            .lineLimit(1)
                        if let rating = station.rating, rating > 0 {
                            Text(String(format: "%.1f", rating))
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.orange)
                        }
                    }
                    Text(station.address.isEmpty ? station.type : station.address)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Label(station.distanceText, systemImage: "location.fill")
                        Text(station.priceText.map { "参考 " + $0 } ?? "参考价未提供")
                        if let open = station.openTime, !open.isEmpty {
                            Text(open).lineLimit(1)
                        }
                    }
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                openInAmap(station)
            } label: {
                Text("高德")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.brand)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Theme.brand.opacity(0.10)))
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceAlt.opacity(0.55))
        }
    }

    private func focus(_ station: ChargerStation) {
        withAnimation(.easeInOut(duration: 0.3)) {
            region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: station.latitude, longitude: station.longitude),
                span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
            )
        }
    }

    private func openInAmap(_ station: ChargerStation) {
        let name = station.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? station.name
        let appURL = URL(string: "iosamap://path?sourceApplication=JiheDrive&dlat=\(station.latitude)&dlon=\(station.longitude)&dname=\(name)&dev=0")
        if let appURL, UIApplication.shared.canOpenURL(appURL) {
            UIApplication.shared.open(appURL)
            return
        }
        let webURL = URL(string: "https://uri.amap.com/marker?position=\(station.longitude),\(station.latitude)&name=\(name)&coordinate=gaode&callnative=1")
        if let webURL { UIApplication.shared.open(webURL) }
    }

    private func loadStations() async {
        guard let center = vehicle.coordinate else {
            loadError = AmapChargerService.ServiceError.noLocation.localizedDescription
            return
        }
        loading = true
        loadError = nil
        defer { loading = false }
        do {
            let result = try await AmapChargerService.search(
                center: center,
                radius: radius,
                key: ChargeCenterStore.amapKey()
            )
            stations = result
            withAnimation(.easeInOut(duration: 0.3)) {
                region = MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
                    span: MKCoordinateSpan(latitudeDelta: 0.045, longitudeDelta: 0.045)
                )
            }
        } catch {
            stations = []
            loadError = error.localizedDescription
        }
    }
}
