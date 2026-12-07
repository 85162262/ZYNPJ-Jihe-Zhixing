import Foundation
import SwiftUI

/// 对齐「用户属性」卡：baseInfo 拿 userId，setting/{userId} 拿头像/昵称/积分/关注/粉丝，
/// 车辆首页补碳贡献，服务充值补智能服务到期；签到天数由 SigninStore 提供。
@MainActor
final class UserProfileStore: ObservableObject {
    struct Profile: Equatable {
        var userId: String
        var nickName: String
        var signature: String
        var avatarURL: URL?
        var score: Int
        var userShowId: String
        var postsNum: Int
        var fansNum: Int
        var likeTimes: Int
        /// 关注数（social setting 接口，缺字段时为 nil，UI 显示「—」）
        var followNum: Int?
        /// 碳贡献，单位 kg（vehicleHomePageV2 的 greenContribution）
        var green: Double?
        /// 智能服务到期日，yyyy-MM-dd
        var serviceEndDate: String?
        /// 智能服务剩余天数（服务端没给就按到期日现算）
        var serviceDaysLeft: Int?
    }

    @Published private(set) var profile: Profile?
    @Published private(set) var loading = false

    /// - Parameter vin: 当前选中的车架号；用于补 碳贡献 / 智能服务到期。为空时只拉账号资料。
    func refresh(vin: String? = nil) async {
        guard ZeehoClient.shared.isLoggedIn else {
            profile = nil
            return
        }
        loading = profile == nil
        defer { loading = false }

        var uid = ZeehoClient.shared.userId ?? ""
        if uid.isEmpty {
            uid = await fetchUserId()
            if !uid.isEmpty { ZeehoClient.shared.userId = uid }
        }
        guard !uid.isEmpty else { return }

        let encoded = uid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uid
        guard let res = try? await ZeehoClient.shared.get("/v1.0/mine/cfmotoservermine/setting/\(encoded)"),
              ZeehoClient.codeString(res["code"]).isEmpty || ZeehoClient.codeString(res["code"]) == "10000",
              let data = res["data"] as? [String: Any] else {
            return
        }
        var next = Profile(
            userId: pick(data["id"], data["userId"], fallback: uid),
            nickName: pick(data["nickName"], data["memoName"], fallback: "极核骑手"),
            signature: pick(data["signature"]),
            avatarURL: url(data["avatar"], data["avatarUrl"], data["headImg"], data["headImage"]),
            score: int(data["score"]),
            userShowId: pick(data["userShowId"]),
            postsNum: int(data["postsNum"]),
            fansNum: int(data["fansNum"]),
            likeTimes: int(data["likeTimes"]),
            followNum: optionalInt(data["followCount"], data["followersNum"], data["attentionNum"], data["followNum"]),
            green: nil,
            serviceEndDate: nil,
            serviceDaysLeft: nil
        )

        if let vin, !vin.isEmpty {
            next.green = await fetchGreenContribution(vin: vin)
            if let service = await fetchService(vin: vin) {
                next.serviceEndDate = service.endDate
                next.serviceDaysLeft = service.daysLeft
            }
        }
        profile = next
    }

    func clear() {
        profile = nil
    }

    // MARK: - 碳贡献 / 智能服务

    private func fetchGreenContribution(vin: String) async -> Double? {
        let encoded = vin.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? vin
        guard let res = try? await ZeehoClient.shared.get("/v1.0/app/cfmotoserverapp/vehicleHomePageV2/\(encoded)"),
              let data = res["data"] as? [String: Any] else { return nil }
        return double(data["greenContribution"], data["green"])
    }

    private struct ServiceState {
        var endDate: String?
        var daysLeft: Int?
    }

    private func fetchService(vin: String) async -> ServiceState? {
        guard let res = try? await ZeehoClient.shared.get(
            "/v1.0/app/cfmotoserverapp/app/service/recharge/vehicle",
            query: ["vinNo": vin]
        ), let data = res["data"] as? [String: Any] else { return nil }

        let list = (data["serviceRechargeVehicleList"] as? [[String: Any]]) ?? []
        guard let row = list.first(where: { pick($0["vinNo"]) == vin }) ?? list.first else { return nil }

        let raw = pick(row["rechargeEndDate"], row["rechargeEndTime"])
        let end = raw.count >= 10 ? String(raw.prefix(10)) : raw
        var days = optionalInt(row["remainDays"], row["remainingDays"], row["surplusDays"], row["lastUseDate"])
        if days == nil, !end.isEmpty { days = Self.daysUntil(end) }
        return ServiceState(endDate: end.isEmpty ? nil : end, daysLeft: days)
    }

    /// 到期日 → 剩余天数（按北京时间自然日算，避免时区偏差差一天）
    static func daysUntil(_ dateText: String, now: Date = Date()) -> Int? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        guard let end = formatter.date(from: dateText) else { return nil }
        let calendar = formatter.calendar!
        let startOfNow = calendar.startOfDay(for: now)
        let startOfEnd = calendar.startOfDay(for: end)
        return calendar.dateComponents([.day], from: startOfNow, to: startOfEnd).day
    }

    // MARK: - 账号

    private func fetchUserId() async -> String {
        guard let res = try? await ZeehoClient.shared.get(
            "/v1.0/mine/cfmotoservermine/baseInfo",
            query: ["server_name": "SMART"]
        ) else { return "" }
        let data = res["data"] as? [String: Any]
        return pick(data?["id"], data?["userId"])
    }

    private func pick(_ values: Any?..., fallback: String = "") -> String {
        for value in values {
            guard let value, !(value is NSNull) else { continue }
            let text = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, text != "<null>", text != "null" { return text }
        }
        return fallback
    }

    private func int(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        return Int("\(value ?? "")") ?? 0
    }

    private func optionalInt(_ values: Any?...) -> Int? {
        for value in values {
            guard let value, !(value is NSNull) else { continue }
            if let number = value as? NSNumber { return number.intValue }
            if let parsed = Double("\(value)".trimmingCharacters(in: .whitespacesAndNewlines)) {
                return Int(parsed)
            }
        }
        return nil
    }

    private func double(_ values: Any?...) -> Double? {
        for value in values {
            guard let value, !(value is NSNull) else { continue }
            if let number = value as? NSNumber { return number.doubleValue }
            if let parsed = Double("\(value)".trimmingCharacters(in: .whitespacesAndNewlines)) {
                return parsed
            }
        }
        return nil
    }

    private func url(_ values: Any?...) -> URL? {
        for value in values {
            let raw = pick(value)
            guard raw.hasPrefix("http") else { continue }
            return URL(string: raw)
        }
        return nil
    }
}
