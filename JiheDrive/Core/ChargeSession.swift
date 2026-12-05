import Foundation

/// 一次完整充电记录（App 本地计算，不依赖服务端字段）
struct ChargeRecord: Codable, Identifiable {
    var id: String
    let vin: String
    let date: Date
    let startSOC: Int
    let endSOC: Int
    let kWh: Double
}

/// 充电过程中的采样点，用于按真实 SOC 斜率推算充满时间
struct ChargePoint: Codable {
    var t: Double
    var soc: Int
    var power: Double
}

/// 正在进行的充电会话。持久化在 App Group，App 被杀掉、小组件刷新都能接着算。
struct ChargeSessionState: Codable {
    var vin: String = ""
    var active: Bool = false
    var startAt: Double = 0
    var endAt: Double = 0
    var startSOC: Int = 0
    var lastSOC: Int = 0
    var lastAt: Double = 0
    /// 功率积分得到的本次充入电量（kWh）
    var energyKWh: Double = 0
    var lastPowerW: Double = 0
    var points: [ChargePoint] = []
    var capacityAh: Double = 0
    var voltage: Double = 0
    /// 本次电量是用云端「已充电时长 × 当前功率」估算出来的（中途安装新版），
    /// 只用于月度统计，不参与「每 1% 需要多少度」的学习，避免把估算值当真值。
    var seeded: Bool?

    var startDate: Date { Date(timeIntervalSince1970: startAt) }
    var lastDate: Date { Date(timeIntervalSince1970: lastAt) }

    /// 充电时长（秒），用于“已充电时长”
    var elapsedSeconds: Double {
        guard startAt > 0 else { return 0 }
        let end = active ? Date().timeIntervalSince1970 : (endAt > 0 ? endAt : lastAt)
        return max(0, end - startAt)
    }
}

struct ChargeMonthTotals {
    var count = 0
    var kWh = 0.0
    var cost = 0.0
    var active = false
    var activeKWh = 0.0
    var activeCost = 0.0
}

/// App 与桌面小组件共用的充电计算核心：
/// - 功率积分累计本次充入电量（不依赖云端的 powerChargeMonth）
/// - 本月次数 / 电量 / 电费全部由本机记录实时算出
/// - 充满剩余时间优先用真实 SOC 斜率，其次用学习到的“每 1% 电量”与当前功率
enum ChargeSession {
    static let sessionKey = "charge_session_v1"
    static let recordsKey = "chargeLocalRecords"
    static let priceKey = "chargeElectricityPrice"
    static let learnedKey = "chargeKWhPerPercent"

    static var store: UserDefaults { WidgetSnapshot.suiteDefaults() ?? .standard }

    // MARK: - 读写

    static func load() -> ChargeSessionState {
        for defaults in candidates() {
            if let data = defaults.data(forKey: sessionKey),
               let state = try? JSONDecoder().decode(ChargeSessionState.self, from: data) {
                return state
            }
        }
        return ChargeSessionState()
    }

    static func save(_ state: ChargeSessionState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        for defaults in candidates() {
            defaults.set(data, forKey: sessionKey)
        }
    }

    static func loadRecords() -> [ChargeRecord] {
        for defaults in candidates() {
            if let data = defaults.data(forKey: recordsKey),
               let list = try? JSONDecoder().decode([ChargeRecord].self, from: data) {
                return list
            }
        }
        return []
    }

    static func saveRecords(_ records: [ChargeRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        for defaults in candidates() {
            defaults.set(data, forKey: recordsKey)
        }
    }

    static func price() -> Double {
        for defaults in candidates() {
            if let value = defaults.object(forKey: priceKey) as? Double, value > 0 { return value }
        }
        return 0.60
    }

    /// App Group 优先；没有 App Group（未保留 entitlement）时退回本进程标准域，至少 App 内统计可用。
    private static func candidates() -> [UserDefaults] {
        if let suite = WidgetSnapshot.suiteDefaults() {
            return [suite, .standard]
        }
        return [.standard]
    }

    // MARK: - 采集

    static func power(_ battery: BatteryInfo?) -> Double {
        guard let battery else { return 0 }
        if let value = battery.power, value.isFinite, abs(value) > 1 { return abs(value) }
        if let amps = battery.current, battery.voltage > 0, amps.isFinite {
            return abs(amps) * battery.voltage
        }
        return 0
    }

    /// 每次拿到电池读数时调用。返回更新后的会话。
    /// 充电中 -> 非充电时会置 active=false 并写 endAt，调用方据此落一条月度记录。
    @discardableResult
    static func ingest(_ battery: BatteryInfo?, vin: String? = nil, now: Date = Date()) -> ChargeSessionState {
        var state = load()
        guard let battery else { return state }
        let t = now.timeIntervalSince1970
        let soc = min(max(battery.level, 0), 100)
        let watts = power(battery)
        let targetVin = (vin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if battery.isPulledOut || !battery.isLiveCharging {
            if state.active {
                state.active = false
                state.endAt = t
                save(state)
            }
            return state
        }

        let switchedCar = state.active
            && !state.vin.isEmpty
            && !targetVin.isEmpty
            && !WidgetSnapshot.sameVin(state.vin, targetVin)
        if !state.active || switchedCar {
            var fresh = ChargeSessionState()
            fresh.active = true
            fresh.vin = targetVin
            fresh.startAt = t
            fresh.startSOC = soc
            fresh.lastSOC = soc
            fresh.lastAt = t
            fresh.lastPowerW = watts
            fresh.capacityAh = battery.capacity ?? 0
            fresh.voltage = battery.voltage
            fresh.points = [ChargePoint(t: t, soc: soc, power: watts)]
            // 中途装上新版 / App 重启：用云端“已充电时长 × 当前功率”补上已经充进去的电，
            // 这样第一次打开“本月充电”就不是 0 度。
            let elapsed = parseElapsed(battery.chargeTimeString)
            if elapsed > 300, watts > 50 {
                fresh.startAt = t - elapsed
                fresh.energyKWh = watts / 1000 * elapsed / 3600
                fresh.seeded = true
            }
            save(fresh)
            return fresh
        }

        let dt = t - state.lastAt
        if watts > 50 {
            if dt >= 10, dt <= 6 * 3600 {
                // 两次读数之间按平均功率积分；App 被杀/小组件低频刷新也能补回来
                let avg = state.lastPowerW > 50 ? (state.lastPowerW + watts) / 2 : watts
                state.energyKWh += avg / 1000 * dt / 3600
            } else if dt > 6 * 3600 {
                // 超长空档最多补 6 小时，避免隔天再打开时虚高
                state.energyKWh += watts / 1000 * 6
            }
        }

        let gain = soc - state.startSOC
        if gain >= 3, state.energyKWh > 0, state.seeded != true {
            let perPercent = state.energyKWh / Double(gain)
            if perPercent > 0.0005, perPercent < 0.15 {
                let old = store.object(forKey: learnedKey) as? Double ?? 0
                let blended = old > 0 ? old * 0.6 + perPercent * 0.4 : perPercent
                store.set(blended, forKey: learnedKey)
                UserDefaults.standard.set(blended, forKey: learnedKey)
            }
        }

        if soc != state.lastSOC || t - (state.points.last?.t ?? 0) > 120 {
            state.points.append(ChargePoint(t: t, soc: soc, power: watts))
            if state.points.count > 240 {
                state.points.removeFirst(state.points.count - 240)
            }
        }
        state.lastSOC = soc
        state.lastAt = t
        state.lastPowerW = watts
        if state.capacityAh <= 0, let cap = battery.capacity, cap > 0 { state.capacityAh = cap }
        if state.voltage <= 0 { state.voltage = battery.voltage }
        save(state)
        return state
    }

    /// 会话结束时的充入电量：优先功率积分，缺失时退回容量 × 电量差
    static func energy(of state: ChargeSessionState) -> Double {
        if state.energyKWh > 0.01 { return state.energyKWh }
        let delta = max(0, state.lastSOC - state.startSOC)
        guard delta > 0, state.capacityAh > 0, state.voltage > 0 else { return 0 }
        return state.capacityAh * state.voltage / 1000 * Double(delta) / 100
    }

    // MARK: - 本月统计

    static func monthTotals(price: Double? = nil, now: Date = Date()) -> ChargeMonthTotals {
        let unit = price ?? self.price()
        let calendar = Calendar.current
        var totals = ChargeMonthTotals()
        for record in loadRecords() where calendar.isDate(record.date, equalTo: now, toGranularity: .month) {
            totals.count += 1
            totals.kWh += max(0, record.kWh)
        }
        let session = load()
        if session.active, session.startAt > 0,
           calendar.isDate(session.startDate, equalTo: now, toGranularity: .month) {
            totals.count += 1
            totals.active = true
            totals.activeKWh = max(0, session.energyKWh)
            totals.kWh += totals.activeKWh
            totals.activeCost = totals.activeKWh * unit
        }
        totals.cost = totals.kWh * unit
        return totals
    }

    // MARK: - 剩余充满时间

    /// 返回充满所需分钟数；数据不足返回 nil。
    /// 顺序：真实 SOC 斜率 -> 学习到的每 1% 电量 -> 容量/电压模型。
    static func remainingMinutes(soc: Int, powerW: Double, state: ChargeSessionState? = nil) -> Int? {
        let level = min(max(soc, 0), 100)
        if level >= 100 { return 0 }
        let session = state ?? load()

        if let minutes = slopeMinutes(points: session.points, soc: level) {
            return minutes
        }
        guard powerW > 50 else { return nil }
        let learned = store.object(forKey: learnedKey) as? Double ?? 0
        if learned > 0.0005, learned < 0.15 {
            let minutes = learned * Double(100 - level) / (powerW / 1000) * 60
            if let clamped = clamp(minutes) { return clamped }
        }
        if session.capacityAh > 0, session.voltage > 30 {
            let packWh = session.capacityAh * session.voltage
            if packWh > 200, packWh < 10000 {
                let minutes = packWh * Double(100 - level) / 100 / powerW * 60
                if let clamped = clamp(minutes) { return clamped }
            }
        }
        return nil
    }

    /// 解析云端“已充电时长”，如 "2h24min" / "2 时 24 分" / "02:24:00"
    static func parseElapsed(_ text: String?) -> Double {
        guard var raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return 0 }
        raw = raw.replacingOccurrences(of: "剩余", with: "")
            .replacingOccurrences(of: "已充电", with: "")
        if raw.contains(":") {
            let parts = raw.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
            if parts.count == 3 { return Double(parts[0] * 3600 + parts[1] * 60 + parts[2]) }
            if parts.count == 2 { return Double(parts[0] * 3600 + parts[1] * 60) }
        }
        let numbers = raw.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let first = numbers.first else { return 0 }
        let lower = raw.lowercased()
        if raw.contains("时") || raw.contains("小时") || lower.contains("h") {
            let minutes = numbers.count > 1 ? numbers[1] : 0
            return Double(first * 3600 + minutes * 60)
        }
        if raw.contains("分") || lower.contains("m") {
            return Double(first * 60)
        }
        return 0
    }

    private static func slopeMinutes(points: [ChargePoint], soc: Int) -> Int? {
        guard points.count >= 3 else { return nil }
        let cutoff = Date().timeIntervalSince1970 - 40 * 60
        let pts = points.filter { $0.t >= cutoff && $0.soc > 0 }
        guard pts.count >= 3, let first = pts.first, let last = pts.last,
              last.t - first.t >= 180 else { return nil }
        let t0 = first.t
        var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
        for point in pts {
            let x = (point.t - t0) / 60
            let y = Double(point.soc)
            sx += x; sy += y; sxx += x * x; sxy += x * y
        }
        let n = Double(pts.count)
        let denom = n * sxx - sx * sx
        guard denom > 0.01 else { return nil }
        let slope = (n * sxy - sx * sy) / denom
        guard slope > 0.02 else { return nil }
        return clamp(Double(100 - soc) / slope)
    }

    private static func clamp(_ minutes: Double) -> Int? {
        guard minutes.isFinite, minutes > 0, minutes < 720 else { return nil }
        return max(1, Int(minutes.rounded()))
    }

    // MARK: - 文案

    static func shortText(_ minutes: Int) -> String {
        if minutes <= 0 { return "已充满" }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours > 0 {
            return rest == 0 ? "\(hours)h" : "\(hours)h\(rest)m"
        }
        return "\(rest)m"
    }

    static func longText(_ minutes: Int) -> String {
        if minutes <= 0 { return "已充满" }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours > 0 {
            return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
        }
        return "\(rest) 分钟"
    }

    /// 已充电时长（云端 chargeTimeString 为准，缺失时用本机会话）
    static func elapsedText(state: ChargeSessionState) -> String {
        let seconds = state.elapsedSeconds
        guard seconds >= 60 else { return "" }
        let minutes = Int(seconds / 60)
        let hours = minutes / 60
        let rest = minutes % 60
        if hours > 0 {
            return rest == 0 ? "\(hours)h" : "\(hours)h\(rest)m"
        }
        return "\(rest)m"
    }
}
