import Foundation
import SwiftUI

/// 「任务」页的数据与执行，对齐新版客户端的 CouiTaskService / CouiTaskSingleRunner：
/// 任务表来自 `integral/getByUserId` 的 `ps0003_01_002_VOList`，`completeFlag == "0"` 视为已完成；
/// 有完成接口的只有 1023 发帖 / 1026 点赞 / 1024 分享，其余是被动任务。
@MainActor
final class TaskCenter: ObservableObject {
    struct Item: Identifiable {
        let code: String
        let name: String
        let points: String
        let remarks: String
        let done: Bool

        var id: String { code }
        var actionable: Bool { TaskCenter.actionCodes.contains(code) }
    }

    struct LogLine: Identifiable {
        enum Tone {
            case ok
            case info
            case fail
        }

        let id = UUID()
        let at: Date
        let text: String
        let tone: Tone
    }

    static let actionCodes: Set<String> = ["1023", "1026", "1024"]
    static let hiddenCodes: Set<String> = ["1012", "1017", "1001"]

    @Published private(set) var items: [Item] = []
    @Published private(set) var logs: [LogLine] = []
    @Published private(set) var totalPoints = "—"
    @Published private(set) var loading = false
    @Published private(set) var running = false
    @Published private(set) var runningCode = ""
    @Published private(set) var loadedOnce = false
    @Published var error: String?

    private let mine = "/v1.0/mine/cfmotoservermine"
    private let logLimit = 200

    var activeItems: [Item] { items.filter { $0.actionable } }
    var passiveItems: [Item] { items.filter { !$0.actionable } }

    // MARK: - 读取

    func refresh(silent: Bool = false) async {
        guard ZeehoClient.shared.isLoggedIn else {
            items = []
            loadedOnce = true
            return
        }
        guard let uid = ZeehoClient.shared.userId, !uid.isEmpty else {
            error = "缺少账号 ID"
            loadedOnce = true
            return
        }
        loading = items.isEmpty && !silent
        defer { loading = false }

        async let taskList = fetchTasks(uid: uid)
        async let total = fetchTotal()
        let (list, points) = await (taskList, total)
        items = list
        if let points { totalPoints = points }
        loadedOnce = true

        let signin = SigninStore.shared
        await signin.refresh()
        if !silent {
            append("任务列表 \(items.count) 项 · 总积分 \(totalPoints)", tone: .ok)
            append("签到状态：连签 \(signin.streakDays) 天 · \(signin.signedToday ? "今日已签" : "今日未签")", tone: .ok)
            append("状态已刷新", tone: .info)
        }
    }

    private func fetchTasks(uid: String) async -> [Item] {
        guard let res = try? await ZeehoClient.shared.get(
            "\(mine)/integral/getByUserId",
            query: ["userId": uid, "page": "1", "pageSize": "30"]
        ) else {
            error = "任务列表读取失败"
            return items
        }
        let code = ZeehoClient.codeString(res["code"])
        guard code.isEmpty || code == "10000" else {
            error = ZeehoClient.errorText(res) ?? "任务列表读取失败（\(code)）"
            return items
        }
        error = nil
        return Self.rows(from: res["data"]).compactMap { row in
            let code = Self.text(row["code"])
            guard !code.isEmpty, !Self.hiddenCodes.contains(code) else { return nil }
            let name = Self.text(row["name"], row["ruleName"], row["title"])
            return Item(
                code: code,
                name: name.isEmpty ? code : name,
                points: Self.text(row["integralNumber"], row["integral"], row["score"]),
                remarks: Self.text(row["remarks"], row["remark"], row["description"]),
                done: Self.text(row["completeFlag"]) == "0"
            )
        }
    }

    private func fetchTotal() async -> String? {
        guard let res = try? await ZeehoClient.shared.get("\(mine)/integral/totalIntegral") else { return nil }
        let data = res["data"]
        if let number = data as? NSNumber { return "\(number.intValue)" }
        if let number = data as? Int { return "\(number)" }
        if let text = data as? String, !text.isEmpty, text != "<null>" { return text }
        if let map = data as? [String: Any] {
            for key in ["integralTotal", "availableIntegralTotal", "totalIntegral", "total"] {
                let text = Self.text(map[key])
                if !text.isEmpty, text != "<null>" { return text }
            }
        }
        return nil
    }

    // MARK: - 执行

    func signInNow() async {
        let signin = SigninStore.shared
        if signin.signedToday {
            append("签到:今日已签", tone: .ok)
            return
        }
        await signin.signInToday()
        if let failure = signin.error, !failure.isEmpty {
            append("签到:\(failure)", tone: .fail)
        } else {
            append(signin.signedToday ? "签到:OK" : "签到:未确认", tone: signin.signedToday ? .ok : .fail)
        }
    }

    /// 一键执行：签到 → 逐条主动任务 → 盲盒 → 刷新复核。
    func runAll(content: String, interval: TimeInterval, deleteAfterPost: Bool) async {
        guard !running else { return }
        running = true
        defer { running = false }

        append("开始一键执行", tone: .info)
        await signInNow()
        await refresh(silent: true)

        var failed = 0
        for item in activeItems where !item.done {
            let ok = await execute(code: item.code, content: content, deleteAfterPost: deleteAfterPost)
            if !ok { failed += 1 }
            await pause(interval)
            await refresh(silent: true)
        }

        await claimPrize()

        await refresh(silent: true)
        let pending = pendingCount
        append(
            failed == 0 && pending == 0 ? "一键执行完成" : "一键执行结束 · 待完成 \(pending) 项",
            tone: failed == 0 && pending == 0 ? .ok : .info
        )
    }

    /// 单条执行：只跑一条主动任务，跑完复核 completeFlag。
    func runOne(code: String, content: String, interval: TimeInterval, deleteAfterPost: Bool) async {
        guard !running else { return }
        running = true
        runningCode = code
        defer {
            running = false
            runningCode = ""
        }
        if code == "signin" {
            await signInNow()
            await claimPrize()
            await refresh(silent: true)
            return
        }
        _ = await execute(code: code, content: content, deleteAfterPost: deleteAfterPost)
        await pause(interval)
        await refresh(silent: true)
    }

    private func execute(code: String, content: String, deleteAfterPost: Bool) async -> Bool {
        guard let uid = ZeehoClient.shared.userId, !uid.isEmpty else {
            append("缺少账号 ID，无法执行", tone: .fail)
            return false
        }
        runningCode = code
        defer { runningCode = "" }

        switch code {
        case "1023":
            let result = await CommunityTask.publish(content: content, userId: uid, deleteAfter: deleteAfterPost)
            append(result.summary, tone: result.success ? .ok : .fail)
            guard result.success else { return false }
            return await verify(code: code, uid: uid)
        case "1026":
            let result = await CommunityTask.likeFromSquare()
            append(result.summary, tone: result.success ? .ok : .fail)
            guard result.success else { return false }
            return await verify(code: code, uid: uid)
        case "1024":
            let result = await CommunityTask.shareFromSquare()
            append(result.summary, tone: result.success ? .ok : .fail)
            guard result.success else { return false }
            return await verify(code: code, uid: uid)
        default:
            append("被动任务没有完成接口", tone: .info)
            return false
        }
    }

    /// 以服务端 completeFlag 为准复核，不用「请求成功」冒充完成。
    private func verify(code: String, uid: String) async -> Bool {
        guard let res = try? await ZeehoClient.shared.get(
            "\(mine)/integral/getByUserId",
            query: ["userId": uid, "page": "1", "pageSize": "30"]
        ) else {
            append("复核失败：任务表读取失败", tone: .fail)
            return false
        }
        let row = Self.rows(from: res["data"]).first { Self.text($0["code"]) == code }
        let done = row.map { Self.text($0["completeFlag"]) == "0" } ?? false
        append(done ? "复核:已完成" : "复核:未完成", tone: done ? .ok : .fail)
        return done
    }

    private func claimPrize() async {
        let signin = SigninStore.shared
        await signin.openBlindBoxIfNeeded()
        if let message = signin.lotteryMessage, !message.isEmpty {
            append(message, tone: .info)
        }
    }

    var pendingCount: Int {
        var count = activeItems.filter { !$0.done }.count
        if !SigninStore.shared.signedToday { count += 1 }
        return count
    }

    func clearLogs() {
        logs.removeAll()
    }

    private func pause(_ interval: TimeInterval) async {
        let seconds = max(0.2, min(interval, 10))
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func append(_ text: String, tone: LogLine.Tone) {
        logs.append(LogLine(at: Date(), text: text, tone: tone))
        if logs.count > logLimit {
            logs.removeFirst(logs.count - logLimit)
        }
    }

    // MARK: - 解析

    private static func rows(from data: Any?) -> [[String: Any]] {
        if let list = data as? [[String: Any]] { return list }
        guard let map = data as? [String: Any] else { return [] }
        if let list = map["ps0003_01_002_VOList"] as? [[String: Any]] { return list }
        if let list = map["list"] as? [[String: Any]] { return list }
        if let list = map["records"] as? [[String: Any]] { return list }
        for value in map.values {
            if let list = value as? [[String: Any]], list.first?["completeFlag"] != nil { return list }
        }
        return []
    }

    private static func text(_ values: Any?...) -> String {
        for value in values {
            guard let value, !(value is NSNull) else { continue }
            let raw = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty, raw != "<null>", raw != "null" { return raw }
        }
        return ""
    }
}
