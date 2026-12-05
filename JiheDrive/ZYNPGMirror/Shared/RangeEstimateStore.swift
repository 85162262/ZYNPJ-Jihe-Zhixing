import Foundation
import Combine

struct RealRangeEstimate {
    let fullRangeKm: Double
    let remainingRangeKm: Double
    let kmPerPercent: Double
    let sampleKm: Double
    let sampleSoc: Double
    let consumptionWhPerKm: Double?
    let capacityWh: Double?
    let remainingWh: Double?
    let stateOfCharge: Int
    let voltage: Double
    let updatedAt: Date
    let sampleCount: Int
    let cycleCount: Double
    let isPrecise: Bool
}

struct LocalRangeEstimate {
    let fullRangeKm: Double
    let kmPerPercent: Double
    let sampleKm: Double
    let sampleSoc: Double
    let sampleCount: Int
    let consumptionWhPerKm: Double?
    let isPrecise: Bool
}

/// 一段可复算的放电样本：车辆总里程差 + BMS 电量下降。
struct RangeTripSample: Codable, Identifiable {
    var id = UUID()
    var startAt: Date
    var endAt: Date
    var distanceKm: Double
    var socDrop: Double
    var energyWh: Double?
    var startSoc: Int
    var endSoc: Int
    var startMileageKm: Double
    var endMileageKm: Double
    var source: String

    var kmPerPercent: Double { socDrop > 0 ? distanceKm / socDrop : 0 }
    var whPerKm: Double? {
        guard let energyWh, distanceKm > 0, energyWh > 0 else { return nil }
        return energyWh / distanceKm
    }
}

private struct StoredRangeHistory: Codable {
    var vin: String
    var samples: [RangeTripSample]
    var anchorMileageKm: Double?
    var anchorSoc: Int?
    var anchorWh: Double?
    var anchorAt: Date?
    var updatedAt: Date
}

/// 把每次 BMS 电量下降 ≥2% 的骑行片段写入本地 JSON/CSV。
/// 续航按所有已保存片段加权计算；累计放电达到 100%（约 1 次完整电池循环）后才标记为“精准”。
final class RangeEstimateStore: ObservableObject {
    static let shared = RangeEstimateStore()

    @Published private(set) var estimate: RealRangeEstimate?
    /// 只用已保存的历史片段算出的满电续航；不依赖当前 BMS 连接，供断连时兜底显示。
    @Published private(set) var localEstimate: LocalRangeEstimate?
    @Published private(set) var sampleKm: Double = 0
    @Published private(set) var sampleSoc: Double = 0
    @Published private(set) var lastSampleAt: Date?
    @Published private(set) var records: [RangeTripSample] = []
    @Published private(set) var sampleCount: Int = 0
    @Published private(set) var cycleProgress: Double = 0
    @Published private(set) var isPrecise = false
    @Published private(set) var lastBackupAt: Date?
    @Published private(set) var backupMessage = "等待首次保存"

    private var vin: String?
    private var anchorMileage: Double?
    private var anchorSoc: Int?
    private var anchorWh: Double?
    private var anchorAt: Date?
    private var lastEstimateKey = ""

    private init() {
        restoreFromPersistedStore()
    }

    // MARK: - 输入

    func ingest(reading: ANTBMSReading?, vin: String?, mileageKm: Double?) {
        guard let reading, let vin, !vin.isEmpty, let mileage = mileageKm, mileage > 0 else { return }
        guard reading.voltage > 20, reading.stateOfCharge > 0, reading.stateOfCharge <= 100 else { return }

        if self.vin != vin {
            if let old = self.vin { persist(vin: old) }
            self.vin = vin
            load(vin: vin)
            if anchorMileage == nil || anchorSoc == nil {
                resetAnchor(reading: reading, mileage: mileage)
                persist(vin: vin)
            }
            publishEstimate(reading)
            return
        }

        guard let anchorMileage, let anchorSoc else {
            resetAnchor(reading: reading, mileage: mileage)
            persist(vin: vin)
            publishEstimate(reading)
            return
        }

        let distance = mileage - anchorMileage
        guard distance >= 0 else {
            resetAnchor(reading: reading, mileage: mileage)
            persist(vin: vin)
            publishEstimate(reading)
            return
        }

        // 车辆总里程更新不频繁，短于 250 米的变化先积累。
        guard distance >= 0.25 else {
            publishEstimate(reading)
            return
        }

        let socDrop = Double(anchorSoc - reading.stateOfCharge)

        if socDrop < 0 {
            // 充电或 BMS 电量回跳：只重置基准，不丢历史样本。
            resetAnchor(reading: reading, mileage: mileage)
            persist(vin: vin)
            publishEstimate(reading)
            return
        }

        if socDrop >= 2, socDrop <= 45, distance <= 250 {
            appendSample(reading: reading, mileage: mileage, distance: distance,
                         socDrop: socDrop, startSoc: anchorSoc, source: "auto")
            resetAnchor(reading: reading, mileage: mileage)
            persist(vin: vin)
            publishEstimate(reading)
        } else if socDrop > 45 || distance > 120 {
            // BMS 校准跳变 / 长时间没有有效片段：重新起算。
            resetAnchor(reading: reading, mileage: mileage)
            persist(vin: vin)
            publishEstimate(reading)
        } else {
            publishEstimate(reading)
        }
    }

    /// 手动把当前尚未满 2% 的片段收口并写入本地文件。
    @discardableResult
    func saveCurrentSegment(reading: ANTBMSReading?, vin: String?, mileageKm: Double?) -> Bool {
        guard let reading, let vin, !vin.isEmpty, let mileage = mileageKm, mileage > 0 else { return false }
        guard reading.stateOfCharge > 0, reading.stateOfCharge <= 100 else { return false }

        if self.vin != vin {
            self.vin = vin
            load(vin: vin)
        }
        guard let anchorMileage, let anchorSoc else {
            resetAnchor(reading: reading, mileage: mileage)
            persist(vin: vin)
            publishEstimate(reading)
            return false
        }

        let distance = mileage - anchorMileage
        let socDrop = Double(anchorSoc - reading.stateOfCharge)
        guard distance >= 0.1, socDrop >= 0.5, socDrop <= 45, distance <= 250 else {
            if distance < 0 || socDrop < 0 {
                resetAnchor(reading: reading, mileage: mileage)
                persist(vin: vin)
            }
            publishEstimate(reading)
            return false
        }

        appendSample(reading: reading, mileage: mileage, distance: distance,
                     socDrop: socDrop, startSoc: anchorSoc, source: "manual")
        resetAnchor(reading: reading, mileage: mileage)
        persist(vin: vin)
        publishEstimate(reading)
        return true
    }

    // MARK: - 本地文件

    var csvFileURL: URL? {
        guard let vin else { return nil }
        return dataDirectory.appendingPathComponent("range-\(safeFileName(vin)).csv")
    }

    var jsonFileURL: URL? {
        guard let vin else { return nil }
        return dataDirectory.appendingPathComponent("range-\(safeFileName(vin)).json")
    }

    var dataFolderURL: URL { dataDirectory }

    private var dataDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RangeData", isDirectory: true)
    }

    private func safeFileName(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let result = value.unicodeScalars.map { allowed.contains($0) ? String($0) : "_" }.joined()
        return result.isEmpty ? "unknown" : result
    }

    private func persist(vin: String) {
        // 先写钥匙串：即使「文件」App 里的 RangeData 被系统清理，
        // 删除 App 重装后仍然能从钥匙串恢复完整历史。
        _ = backup(vin: vin)

        do {
            try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            let data = try makeEncoder(pretty: true).encode(history(vin: vin))
            try data.write(to: dataDirectory.appendingPathComponent("range-\(safeFileName(vin)).json"), options: .atomic)
            writeCSV(vin: vin)
        } catch {
            // 本地文件写入失败不应影响首页续航展示；钥匙串备份仍已尝试。
        }
    }

    private func history(vin: String) -> StoredRangeHistory {
        StoredRangeHistory(
            vin: vin,
            samples: records,
            anchorMileageKm: anchorMileage,
            anchorSoc: anchorSoc,
            anchorWh: anchorWh,
            anchorAt: anchorAt,
            updatedAt: Date()
        )
    }

    private func makeEncoder(pretty: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if pretty {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        } else {
            encoder.outputFormatting = [.sortedKeys]
        }
        return encoder
    }

    private func decodedHistory(_ data: Data) -> StoredRangeHistory? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(StoredRangeHistory.self, from: data)
    }

    /// 把当前 VIN 的完整历史写入系统钥匙串。iOS 删除 App 时不会删除钥匙串项，
    /// 因此重装新版本后 `restoreFromPersistedStore()` 能自动把数据接回来。
    @discardableResult
    private func backup(vin: String) -> Bool {
        guard let data = try? makeEncoder(pretty: false).encode(history(vin: vin)) else {
            backupMessage = "备份编码失败"
            return false
        }
        let ok = KeychainStore.shared.setData(data, for: .rangeHistory)
        if ok {
            lastBackupAt = Date()
            backupMessage = "已自动备份到系统钥匙串"
        } else {
            backupMessage = "钥匙串备份失败，请保留 RangeData 文件"
        }
        return ok
    }

    /// 供界面手动触发。返回是否写入成功。
    @discardableResult
    func backupNow() -> Bool {
        guard let vin else {
            backupMessage = "还没有车辆 VIN，连接 BMS 后再备份"
            return false
        }
        return backup(vin: vin)
    }

    /// 从钥匙串/本地文件中选择更新时间最新的一份恢复。返回恢复的片段数。
    @discardableResult
    func restoreFromPersistedStore() -> Int {
        var histories: [StoredRangeHistory] = []
        if let data = KeychainStore.shared.data(for: .rangeHistory),
           let history = decodedHistory(data) {
            histories.append(history)
        }
        if let urls = try? FileManager.default.contentsOfDirectory(
            at: dataDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) {
            for url in urls where url.pathExtension.lowercased() == "json" {
                if let data = try? Data(contentsOf: url), let history = decodedHistory(data) {
                    histories.append(history)
                }
            }
        }
        guard let newest = histories.max(by: { $0.updatedAt < $1.updatedAt }) else {
            return 0
        }
        apply(newest)
        return newest.samples.count
    }

    private func apply(_ history: StoredRangeHistory) {
        vin = history.vin
        records = history.samples
        anchorMileage = history.anchorMileageKm
        anchorSoc = history.anchorSoc
        anchorWh = history.anchorWh
        anchorAt = history.anchorAt
        lastSampleAt = history.samples.last?.endAt
        recomputeSummary()
    }

    private func writeCSV(vin: String) {
        let formatter = ISO8601DateFormatter()
        var lines = ["开始时间,结束时间,里程(km),电量下降(%),起始电量(%),结束电量(%),估算能耗(Wh),每公里能耗(Wh/km),每1%电量里程(km),起始总里程,结束总里程,来源"]
        for sample in records {
            let energy = sample.energyWh.map { f($0, 1) } ?? ""
            let whKm = sample.whPerKm.map { f($0, 2) } ?? ""
            lines.append([
                formatter.string(from: sample.startAt),
                formatter.string(from: sample.endAt),
                f(sample.distanceKm, 2),
                f(sample.socDrop, 1),
                "\(sample.startSoc)",
                "\(sample.endSoc)",
                energy,
                whKm,
                f(sample.kmPerPercent, 3),
                f(sample.startMileageKm, 1),
                f(sample.endMileageKm, 1),
                sample.source
            ].joined(separator: ","))
        }
        let csv = "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
        if let data = csv.data(using: .utf8) {
            try? data.write(to: dataDirectory.appendingPathComponent("range-\(safeFileName(vin)).csv"), options: .atomic)
        }
    }

    private func load(vin: String) {
        records = []
        anchorMileage = nil
        anchorSoc = nil
        anchorWh = nil
        anchorAt = nil
        lastEstimateKey = ""
        estimate = nil
        localEstimate = nil

        var histories: [StoredRangeHistory] = []
        let url = dataDirectory.appendingPathComponent("range-\(safeFileName(vin)).json")
        if let data = try? Data(contentsOf: url), let history = decodedHistory(data), history.vin == vin {
            histories.append(history)
        }
        if let data = KeychainStore.shared.data(for: .rangeHistory),
           let history = decodedHistory(data), history.vin == vin {
            histories.append(history)
        }
        if let newest = histories.max(by: { $0.updatedAt < $1.updatedAt }) {
            apply(newest)
            return
        }
        migrateLegacy(vin: vin)
        recomputeSummary()
    }

    /// 兼容 1.8/1.9 只存了累计值的旧数据，导入成一条历史片段。
    private func migrateLegacy(vin: String) {
        let defaults = UserDefaults.standard
        let km = defaults.double(forKey: "range.totalKm.\(vin)")
        let soc = defaults.double(forKey: "range.totalSoc.\(vin)")
        let wh = defaults.double(forKey: "range.totalWh.\(vin)")
        guard km >= 0.5, soc >= 0.5, soc <= 60 else { return }
        let now = Date()
        records = [RangeTripSample(
            startAt: now, endAt: now, distanceKm: km, socDrop: soc,
            energyWh: wh > 0 ? wh : nil,
            startSoc: 100, endSoc: max(0, 100 - Int(soc.rounded())),
            startMileageKm: 0, endMileageKm: km, source: "legacy"
        )]
    }

    // MARK: - 计算

    private func appendSample(reading: ANTBMSReading, mileage: Double,
                              distance: Double, socDrop: Double, startSoc: Int, source: String) {
        let whNow = reading.remainingAh * reading.voltage
        let energyWh: Double?
        if let anchorWh, anchorWh > whNow, whNow > 0 {
            energyWh = anchorWh - whNow
        } else {
            energyWh = nil
        }
        let sample = RangeTripSample(
            startAt: anchorAt ?? Date(),
            endAt: Date(),
            distanceKm: distance,
            socDrop: socDrop,
            energyWh: energyWh,
            startSoc: startSoc,
            endSoc: reading.stateOfCharge,
            startMileageKm: mileage - distance,
            endMileageKm: mileage,
            source: source
        )
        records.append(sample)
        if records.count > 600 { records.removeFirst(records.count - 600) }
        lastSampleAt = sample.endAt
    }

    private func recomputeSummary() {
        let valid = validSamples()
        sampleKm = valid.reduce(0) { $0 + $1.distanceKm }
        sampleSoc = valid.reduce(0) { $0 + $1.socDrop }
        sampleCount = valid.count
        cycleProgress = min(1, sampleSoc / 100)
        isPrecise = sampleSoc >= 100 && valid.count >= 2
        recomputeLocalEstimate()
    }

    /// 单靠本地历史片段算满电续航，不需要当前 BMS 读数；断连时首页用它兜底。
    private func recomputeLocalEstimate() {
        let kept = filteredSamples()
        let totalKm = kept.reduce(0) { $0 + $1.distanceKm }
        let totalSoc = kept.reduce(0) { $0 + $1.socDrop }
        guard totalKm >= 1.0, totalSoc >= 1.5 else { localEstimate = nil; return }
        let kmPerPercent = totalKm / totalSoc
        let fullRange = kmPerPercent * 100
        guard fullRange >= 5, fullRange <= 400 else { localEstimate = nil; return }
        let energySamples = kept.compactMap { sample -> (Double, Double)? in
            guard let energyWh = sample.energyWh, energyWh > 0 else { return nil }
            return (energyWh, sample.distanceKm)
        }
        let totalWh = energySamples.reduce(0) { $0 + $1.0 }
        let energyKm = energySamples.reduce(0) { $0 + $1.1 }
        localEstimate = LocalRangeEstimate(
            fullRangeKm: fullRange,
            kmPerPercent: kmPerPercent,
            sampleKm: totalKm,
            sampleSoc: totalSoc,
            sampleCount: kept.count,
            consumptionWhPerKm: energyKm > 0 ? totalWh / energyKm : nil,
            isPrecise: isPrecise)
    }

    private func validSamples() -> [RangeTripSample] {
        records.filter {
            $0.distanceKm >= 0.1 && $0.distanceKm <= 300 &&
            $0.socDrop >= 0.5 && $0.socDrop <= 60
        }
    }

    /// 剔除明显异常片段（例如 BMS 校准、里程跳变），保留主体数据。
    private func filteredSamples() -> [RangeTripSample] {
        let valid = validSamples()
        guard valid.count >= 3 else { return valid }
        let ratios = valid.map { $0.kmPerPercent }.sorted()
        let median = ratios[ratios.count / 2]
        guard median > 0 else { return valid }
        return valid.filter { sample in
            let ratio = sample.kmPerPercent
            return ratio >= median * 0.40 && ratio <= median * 2.50
        }
    }

    private func publishEstimate(_ reading: ANTBMSReading) {
        recomputeSummary()
        guard sampleKm >= 1.5, sampleSoc >= 2 else {
            if estimate != nil {
                estimate = nil
                lastEstimateKey = ""
            }
            return
        }

        let kept = filteredSamples()
        let totalKm = kept.reduce(0) { $0 + $1.distanceKm }
        let totalSoc = kept.reduce(0) { $0 + $1.socDrop }
        guard totalKm >= 1.0, totalSoc >= 1.5 else { return }

        let kmPerPercent = totalKm / totalSoc
        let socFullRange = kmPerPercent * 100
        guard socFullRange >= 5, socFullRange <= 400 else { return }

        let energySamples = kept.compactMap { sample -> (Double, Double)? in
            guard let energyWh = sample.energyWh, energyWh > 0 else { return nil }
            return (energyWh, sample.distanceKm)
        }
        let totalWh = energySamples.reduce(0) { $0 + $1.0 }
        let energyKm = energySamples.reduce(0) { $0 + $1.1 }
        let consumption = energyKm > 0 ? totalWh / energyKm : nil

        let capacityWh = reading.capacityAh > 0 ? reading.capacityAh * reading.voltage : nil
        var energyFullRange: Double?
        if let consumption, consumption > 0, let capacityWh, capacityWh > 0 {
            let range = capacityWh / consumption
            if range >= 5, range <= 400, abs(range - socFullRange) / socFullRange <= 1.0 {
                energyFullRange = range
            }
        }

        var fullRange = socFullRange
        if isPrecise, let energyFullRange {
            fullRange = socFullRange * 0.60 + energyFullRange * 0.40
        }
        fullRange = min(400, max(5, fullRange))

        let remaining = fullRange * Double(reading.stateOfCharge) / 100
        let remainingWh = reading.remainingAh * reading.voltage
        let key = String(format: "%.1f|%.1f|%d|%d|%.0f",
                         fullRange, totalSoc, kept.count, isPrecise ? 1 : 0,
                         Double(reading.stateOfCharge))
        guard key != lastEstimateKey else { return }
        lastEstimateKey = key

        estimate = RealRangeEstimate(
            fullRangeKm: fullRange,
            remainingRangeKm: remaining,
            kmPerPercent: kmPerPercent,
            sampleKm: totalKm,
            sampleSoc: totalSoc,
            consumptionWhPerKm: consumption,
            capacityWh: capacityWh,
            remainingWh: remainingWh > 0 ? remainingWh : nil,
            stateOfCharge: reading.stateOfCharge,
            voltage: reading.voltage,
            updatedAt: lastSampleAt ?? Date(),
            sampleCount: kept.count,
            cycleCount: sampleSoc / 100,
            isPrecise: isPrecise
        )
    }

    private func resetAnchor(reading: ANTBMSReading, mileage: Double) {
        anchorMileage = mileage
        anchorSoc = reading.stateOfCharge
        anchorWh = reading.remainingAh * reading.voltage
        anchorAt = Date()
    }

    private func f(_ value: Double, _ digits: Int) -> String {
        let format = "%." + String(digits) + "f"
        return String(format: format, locale: Locale(identifier: "en_US_POSIX"), arguments: [value])
    }
}
