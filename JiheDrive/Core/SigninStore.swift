import Foundation
import SwiftUI

@MainActor
final class SigninStore: ObservableObject {
    static let shared = SigninStore()

    @Published private(set) var info: SigninInfo?
    @Published private(set) var totalSignCount: Int?
    @Published private(set) var signedTodayByCount: Bool?
    @Published private(set) var loading = false
    @Published private(set) var signingIn = false
    @Published private(set) var communityRunning = false
    @Published private(set) var communityDone = false
    @Published var error: String?
    @Published private(set) var prizes: [SigninPrize] = []
    @Published private(set) var prizesLoading = false
    @Published private(set) var localStreak = 0
    @Published private(set) var lotteryOpening = false
    @Published var lotteryMessage: String?

    private let defaults = UserDefaults.standard
    private var autoTask: Task<Void, Never>?
    private var lastAutoAttempt: Date?
    private var lastAutoCommunityAttempt: Date?
    private var lastLotteryAttemptDate: String?
    private var signedStatusDay: String?
    private var lastRefreshDay: String?

    private enum Key {
        static let streakCount = "signin.localStreakCount"
        static let streakLast = "signin.localStreakLastDate"
        static let autoSignin = "signin.autoDailyEnabled"
        static let autoBox = "signin.autoBlindBoxEnabled"
        static let autoCommunity = "signin.autoCommunityEnabled"
        static let lotteryDate = "signin.lastLotteryDate"
    }

    init() {
        localStreak = defaults.integer(forKey: Key.streakCount)
        lastLotteryAttemptDate = defaults.string(forKey: Key.lotteryDate)
    }

    var streakDays: Int {
        let server = info?.continueDays ?? 0
        if localStreak > 0 { return max(localStreak, server) }
        return server
    }

    var autoSigninEnabled: Bool {
        defaults.object(forKey: Key.autoSignin) as? Bool ?? true
    }

    var autoBlindBoxEnabled: Bool {
        defaults.object(forKey: Key.autoBox) as? Bool ?? true
    }

    var autoCommunityEnabled: Bool {
        defaults.object(forKey: Key.autoCommunity) as? Bool ?? true
    }

    var signedToday: Bool {
        if let info, info.lastTime != nil {
            return info.signedInToday
        }
        if signedStatusDay == CommunityTask.todayKey(), let value = signedTodayByCount {
            return value
        }
        return info?.signedInToday ?? false
    }

    func applyWidgetSnap(_ snap: WidgetSnap) {
        signedTodayByCount = snap.signedToday
        signedStatusDay = CommunityTask.todayKey()
        communityDone = snap.communityDone
        if snap.totalSignCount > 0 {
            totalSignCount = snap.totalSignCount
        }
        if var current = info {
            if snap.continueDays > 0 { current.continueDays = snap.continueDays }
            info = current
        } else if snap.continueDays > 0 || snap.signedToday {
            info = SigninInfo(
                days: snap.totalSignCount,
                continueDays: snap.continueDays,
                lastTime: snap.signedToday ? CommunityTask.todayKey() : nil,
                scoreList: []
            )
        }
    }

    /// 小组件同步：复用车辆页已拉过的数据，不再打 list/homepage/胎压/今日骑行。
    func syncWidget(model: AppModel, ride: RideTrackService.RideExtra?) async {
        let snap = await WidgetLiveSync.refresh(
            existing: .init(
                vehicle: model.selectedVehicle,
                tire: model.tire,
                ride: ride,
                signedToday: signedToday,
                communityDone: communityDone,
                continueDays: streakDays > 0 ? streakDays : nil,
                totalSignCount: totalSignCount,
                todayScore: info?.todayRuleScore
            ),
            mode: .reuse
        )
        applyWidgetSnap(snap)
    }

    func refresh() async {
        guard ZeehoClient.shared.isLoggedIn else {
            info = nil
            totalSignCount = nil
            signedTodayByCount = nil
            return
        }
        loading = true
        error = nil
        lastRefreshDay = CommunityTask.todayKey()
        defer { loading = false }

        var parsed: SigninInfo?
        let month = String(CommunityTask.todayKey().prefix(7))
        var monthQuery = H5Client.mineQuery
        monthQuery["month"] = month
        do {
            var res = try await H5Client.get("/cfmotoservermine/H5/signin/info", query: monthQuery)
            if ZeehoClient.codeString(res["code"]) != "10000" {
                res = try await H5Client.get("/cfmotoservermine/H5/signin", query: H5Client.mineQuery)
            }
            if ZeehoClient.codeString(res["code"]) == "10000" {
                parsed = SigninInfo.parse(res["data"])
            } else {
                error = ZeehoClient.errorText(res) ?? "签到数据加载失败"
            }
        } catch {
            self.error = error.localizedDescription
        }

        // 连签和开盒日以官方 /H5/signin 直出值为准；日历统计只做兜底。
        if let status = try? await H5Client.get("/cfmotoservermine/H5/signin", query: H5Client.mineQuery),
           ZeehoClient.codeString(status["code"]) == "10000",
           let data = status["data"] as? [String: Any] {
            var merged = parsed ?? SigninInfo.parse(data) ?? SigninInfo()
            if let value = Int("\(data["continueDays"] ?? "")"), value > 0 {
                merged.continueDays = value
            }
            if let value = Int("\(data["signCount"] ?? "")"), value > 0 {
                merged.signCount = value
            }
            let prize = "\(data["signPrizeDate"] ?? "")".trimmingCharacters(in: .whitespaces)
            if !prize.isEmpty, prize != "<null>" { merged.signPrizeDate = prize }
            let last = "\(data["lastTime"] ?? "")".trimmingCharacters(in: .whitespaces)
            if !last.isEmpty, last != "<null>" { merged.lastTime = last }
            parsed = merged
        }

        info = parsed
        if let uid = ZeehoClient.shared.userId, !uid.isEmpty {
            communityDone = await CommunityTask.resolveDone(userId: uid)
        } else {
            communityDone = false
        }

        do {
            let countRes = try await ZeehoClient.shared.get(
                "/v1.0/mine/cfmotoservermine/signin/count"
            )
            if ZeehoClient.codeString(countRes["code"]) == "10000",
               let data = countRes["data"] as? [String: Any] {
                totalSignCount = Int("\(data["count"] ?? "")")
                signedTodayByCount = "\(data["signStatus"] ?? "")" == "1"
                signedStatusDay = CommunityTask.todayKey()
            }
        } catch {
            // count 失败不挡主面板
        }
        syncStreak()
    }

    func loadPrizes() async {
        prizesLoading = true
        defer { prizesLoading = false }
        var query = H5Client.mineQuery
        query["page"] = "1"
        query["pageSize"] = "20"
        guard let res = try? await H5Client.get("/cfmotoservermine/H5/signin/prizesDetail", query: query) else {
            return
        }
        let code = ZeehoClient.codeString(res["code"])
        guard code.isEmpty || code == "10000" else { return }
        prizes = SigninPrize.parse(res["data"])
    }

    func startAutoSigninLoop() {
        guard autoTask == nil else { return }
        autoTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30 * 60 * 1_000_000_000)
                guard !Task.isCancelled else { break }
                await self?.autoSigninIfNeeded()
            }
        }
    }

    /// App 活着（前台或 CarPlay/锁屏保活）时每天执行一次；被系统杀掉后只能等下次打开。
    func autoSigninIfNeeded(force: Bool = false) async {
        guard autoSigninEnabled, ZeehoClient.shared.isLoggedIn, !signingIn else { return }
        let now = Date()
        if !force, let last = lastAutoAttempt, now.timeIntervalSince(last) < 600 { return }
        lastAutoAttempt = now
        if info == nil || lastRefreshDay != CommunityTask.todayKey() {
            await refresh()
        }
        if signedToday {
            if autoBlindBoxEnabled { await openBlindBoxIfNeeded(auto: true) }
            await autoCommunityIfNeeded()
            return
        }
        await signInToday(auto: true)
    }

    private func autoCommunityIfNeeded() async {
        guard autoCommunityEnabled, !communityDone, !communityRunning else { return }
        let now = Date()
        if let last = lastAutoCommunityAttempt, now.timeIntervalSince(last) < 1800 { return }
        lastAutoCommunityAttempt = now
        await runCommunity()
    }

    func signInToday(auto: Bool = false) async {
        guard !signingIn, !signedToday else { return }
        signingIn = true
        defer { signingIn = false }
        do {
            let res = try await H5Client.post(
                "/cfmotoservermine/H5/signin",
                query: H5Client.mineQuery,
                body: [:]
            )
            let code = ZeehoClient.codeString(res["code"])
            guard code == "10000" else {
                error = ZeehoClient.errorText(res) ?? "签到失败"
                return
            }
            recordSign()
            signedTodayByCount = true
            signedStatusDay = CommunityTask.todayKey()
            error = nil
            await refresh()
            await loadPrizes()
            if autoBlindBoxEnabled {
                await openBlindBoxIfNeeded(auto: true)
            }
            if auto || autoCommunityEnabled {
                await autoCommunityIfNeeded()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 连签满 30 天（或官方 signPrizeDate 为今天）自动开盒。
    func openBlindBoxIfNeeded(auto: Bool = false) async {
        guard let info, info.canOpenBlindBox, !lotteryOpening else { return }
        if auto, !autoBlindBoxEnabled { return }
        let today = CommunityTask.todayKey()
        if lastLotteryAttemptDate == today { return }
        lotteryOpening = true
        defer { lotteryOpening = false }
        do {
            var query = H5Client.mineQuery
            query["boxType"] = "0"
            let res = try await H5Client.get(
                "/cfmotoservermine/H5/signin/lottery",
                query: query
            )
            let code = ZeehoClient.codeString(res["code"])
            let data = res["data"] as? [String: Any] ?? [:]
            let prize = data["signPrizesVO"] as? [String: Any] ?? data
            let score = Int("\(prize["integral"] ?? prize["integralScore"] ?? prize["score"] ?? "0")") ?? 0
            let name = "\(prize["prizesName"] ?? prize["prizeName"] ?? "积分")"
            switch code {
            case "10000":
                lastLotteryAttemptDate = today
                defaults.set(today, forKey: Key.lotteryDate)
                lotteryMessage = "盲盒已开启：+\(score) 分 · \(name)"
                await refresh()
                await loadPrizes()
            case "ALREADY_LOTTERY":
                lastLotteryAttemptDate = today
                defaults.set(today, forKey: Key.lotteryDate)
                lotteryMessage = "今日盲盒已经开过"
            case "NO_LOTTERY":
                lastLotteryAttemptDate = today
                defaults.set(today, forKey: Key.lotteryDate)
                lotteryMessage = "今天没有可用盲盒"
            default:
                lotteryMessage = ZeehoClient.errorText(res) ?? "盲盒开启失败（\(code)）"
            }
        } catch {
            lotteryMessage = "盲盒开启失败：\(error.localizedDescription)"
        }
    }

    private func recordSign() {
        let today = CommunityTask.todayKey()
        let yesterday = Self.dayKey(offset: -1)
        let last = defaults.string(forKey: Key.streakLast)
        var count = defaults.integer(forKey: Key.streakCount)
        let server = info?.continueDays ?? 0
        if last == today {
            count = max(max(count, server), 1)
        } else if last == yesterday {
            // 跨月时服务端可能把连签归零；本地昨天签过就继续累加。
            count = max(max(count + 1, server), 1)
        } else {
            count = max(server, 1)
        }
        defaults.set(count, forKey: Key.streakCount)
        defaults.set(today, forKey: Key.streakLast)
        localStreak = count
    }

    private func syncStreak() {
        let today = CommunityTask.todayKey()
        let yesterday = Self.dayKey(offset: -1)
        let last = defaults.string(forKey: Key.streakLast)
        var count = defaults.integer(forKey: Key.streakCount)
        if signedToday {
            let server = info?.continueDays ?? 0
            if last == today {
                count = max(max(count, server), 1)
            } else if last == yesterday {
                count = max(max(count + 1, server), 1)
                defaults.set(today, forKey: Key.streakLast)
            } else {
                count = max(server, 1)
                defaults.set(today, forKey: Key.streakLast)
            }
        } else if let last, last != today, last != yesterday {
            // 两天以上没签，连续记录已断。
            count = 0
        }
        if count > 0 { defaults.set(count, forKey: Key.streakCount) }
        localStreak = count
    }

    private static func dayKey(offset: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func runCommunity() async {
        guard !communityRunning, !communityDone else { return }
        guard let uid = ZeehoClient.shared.userId, !uid.isEmpty else {
            error = "缺少账号 ID，无法做社区任务"
            return
        }
        communityRunning = true
        defer { communityRunning = false }
        // 手动点「社区」也先查积分，已完成只同步状态
        if await CommunityTask.resolveDone(userId: uid) {
            communityDone = true
            return
        }
        let result = await CommunityTask.run(userId: uid)
        communityDone = result.success || CommunityTask.isDoneToday(userId: uid)
        if !result.success {
            error = result.summary
        }
        await refresh()
    }
}
