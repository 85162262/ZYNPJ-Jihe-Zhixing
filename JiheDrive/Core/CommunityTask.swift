import Foundation

/// 社区任务：发帖 → 点赞 → 评论 → 分享 → 删帖（对齐小程序 communityTask.js）
/// 发帖只允许手动点一次；今日已发过就不再 create；临时动态尽量当天/次日自动清理。
enum CommunityTask {
    private static let base = "/v1.0/social/cfmotoserversocial"
    private static let mine = "/v1.0/mine/cfmotoservermine"
    private static let lock = CommunityTaskLock()

    static func todayKey() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    static func isDoneToday(userId: String?) -> Bool {
        guard let userId, !userId.isEmpty else { return false }
        let key = markKey(userId)
        if UserDefaults.standard.bool(forKey: key) { return true }
        return UserDefaults(suiteName: WidgetSnapshot.suiteName)?.bool(forKey: key) ?? false
    }

    static func markDone(userId: String) {
        let key = markKey(userId)
        UserDefaults.standard.set(true, forKey: key)
        let defaults = UserDefaults(suiteName: WidgetSnapshot.suiteName)
        defaults?.set(true, forKey: key)
        defaults?.synchronize()
    }

    /// 今日社区是否完成：本地日期标记或积分明细显示四项已拿满。
    /// 仅“今天有帖”不算完成，否则会跳过点赞/评论/分享。
    static func resolveDone(userId: String) async -> Bool {
        if isDoneToday(userId: userId) { return true }
        if await doneFromIntegral(userId: userId) {
            markDone(userId: userId)
            return true
        }
        return false
    }

    static func dayKey(_ raw: String) -> String? {
        let normalized = raw
            .replacingOccurrences(of: ".", with: "-")
            .replacingOccurrences(of: "/", with: "-")
        guard let match = normalized.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) else {
            return nil
        }
        return String(normalized[match])
    }

    private static func markKey(_ userId: String) -> String {
        "jihe.community.done.\(userId).\(todayKey())"
    }

    struct Result: Sendable {
        var success: Bool
        var summary: String
    }

    static func run(userId: String) async -> Result {
        await lock.run {
            await runLocked(userId: userId)
        }
    }

    private static func runLocked(userId: String) async -> Result {
        // 先把前几天的临时动态清掉，再判断今日任务，避免旧帖占位。
        await cleanupOldTemporaryPosts(userId: userId)
        let doneByPoints = await doneFromIntegral(userId: userId)
        if isDoneToday(userId: userId) || doneByPoints {
            markDone(userId: userId)
            return Result(success: true, summary: "今日社区已完成")
        }

        var steps: [String] = []
        do {
            var existing = await todayPost(userId: userId)
            var postId = existing?.id
            var articleId = existing?.articleId ?? postId

            if postId == nil {
                let content = temporaryContent()
                let create = try await ZeehoClient.shared.post(
                    "\(base)/commonArticle",
                    body: [
                        "postSubInfo": ["topicList": []],
                        "topicid": "",
                        "postcontent": content,
                    ]
                )
                let createCode = ZeehoClient.codeString(create["code"])
                let createMsg = "\(create["message"] ?? create["msg"] ?? "")"
                let createOK = createCode == "10000"
                let createAlready = createMsg.contains("重复")
                    || createMsg.contains("上限")
                    || createMsg.contains("已发")
                    || createMsg.contains("已完成")
                    || createMsg.contains("频繁")
                    || createMsg.contains("过多")
                    || createMsg.contains("次数")
                steps.append(createOK ? "发帖:OK" : (createAlready ? "发帖:已做" : "发帖:FAIL"))
                if createOK || createAlready {
                    // 先记 pending，删除失败/中途退出时下次继续清理
                    if let created = firstID(create["data"]) ?? postId {
                        addPending(created, userId: userId)
                    }
                }
                if !createOK, !createAlready {
                    return Result(success: false, summary: steps.joined(separator: " | "))
                }
                if createOK {
                    postId = firstID(create["data"])
                }
                if postId == nil {
                    existing = await todayPost(userId: userId)
                    postId = existing?.id
                    articleId = existing?.articleId ?? postId
                }
            } else {
                steps.append("发帖:今日已有")
            }

            guard let postId else {
                return Result(success: false, summary: steps.joined(separator: " | "))
            }
            articleId = articleId ?? postId
            addPending(articleId ?? postId, userId: userId)

            try await Task.sleep(nanoseconds: 300_000_000)
            let like = try await ZeehoClient.shared.post(
                "\(base)/socialCommu/likeFavoriteInfo",
                body: ["postId": postId, "kindFlag": "0"]
            )
            let likeOK = ZeehoClient.codeString(like["code"]) == "10000"
            steps.append(likeOK ? "点赞:OK" : "点赞:FAIL")

            try await Task.sleep(nanoseconds: 250_000_000)
            let comment = try await ZeehoClient.shared.post(
                "\(base)/commentInfo",
                body: [
                    "postid": postId,
                    "userId": userId,
                    "comments": commentText(),
                    "sendTos": "[\n\n]",
                ]
            )
            let commentOK = ZeehoClient.codeString(comment["code"]) == "10000"
            steps.append(commentOK ? "评论:OK" : "评论:FAIL")

            try await Task.sleep(nanoseconds: 250_000_000)
            let share = try await ZeehoClient.shared.put("\(base)/article/share/\(postId)")
            let shareOK = ZeehoClient.codeString(share["code"]) == "10000"
            steps.append(shareOK ? "分享:OK" : "分享:FAIL")
            _ = try? await ZeehoClient.shared.get("\(mine)/integral/adjustByShare")

            if likeOK, commentOK, shareOK {
                if let articleId, !articleId.isEmpty {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    let deleted = await deleteArticle(articleId)
                    if deleted {
                        removePending(articleId, userId: userId)
                        steps.append("删除:OK")
                    } else {
                        steps.append("删除:稍后重试")
                    }
                }
                markDone(userId: userId)
            } else {
                steps.append("任务未完成，临时动态保留到下次")
            }
            await cleanupOldTemporaryPosts(userId: userId)
            return Result(success: likeOK && commentOK && shareOK, summary: steps.joined(separator: " | "))
        } catch {
            steps.append(error.localizedDescription)
            return Result(success: false, summary: steps.joined(separator: " | "))
        }
    }

    private static func temporaryContent() -> String {
        "今日签到打卡 \(todayKey())，稍后自动清理。"
    }

    private static func commentText() -> String {
        "今日签到完成，安全骑行。"
    }

    private static func deleteArticle(_ articleId: String) async -> Bool {
        // 上游用 postType=1；旧实现用 0，两个都试一次。
        for type in ["1", "0"] {
            let res = try? await ZeehoClient.shared.delete(
                "\(base)/commonArticle/deleteArticle?articleId=\(articleId)&postType=\(type)"
            )
            if let res, ZeehoClient.codeString(res["code"]) == "10000" { return true }
        }
        return false
    }

    private struct ExistingPost {
        var id: String
        var articleId: String?
    }

    private static func articleList(_ data: Any?) -> [[String: Any]] {
        if let list = data as? [[String: Any]] { return list }
        guard let map = data as? [String: Any] else { return [] }
        return (map["list"] as? [[String: Any]]) ?? (map["records"] as? [[String: Any]]) ?? []
    }

    private static func idOf(_ item: [String: Any], keys: [String] = ["postId", "postid", "uuid", "tuuid", "id", "articleId"]) -> String? {
        for key in keys {
            let text = "\(item[key] ?? "")".trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, text != "<null>" { return text }
        }
        return nil
    }

    private static func todayPost(userId: String) async -> ExistingPost? {
        guard let res = try? await ZeehoClient.shared.get(
            "\(base)/community/mineArticleInfo",
            query: ["userId": userId, "page": "1", "pageSize": "20"]
        ) else { return nil }
        let today = todayKey()
        for item in articleList(res["data"]) {
            let when = "\(item["createDate"] ?? item["createTime"] ?? item["updateDate"] ?? "")"
            guard dayKey(when) == today else { continue }
            guard let id = idOf(item) else { continue }
            return ExistingPost(
                id: id,
                articleId: idOf(item, keys: ["articleId", "articleID", "tuuid", "uuid", "postId", "id"])
            )
        }
        return nil
    }

    private static func pendingKey(_ userId: String) -> String {
        "jihe.community.pendingDelete.\(userId)"
    }

    private static func pendingIDs(_ userId: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: pendingKey(userId)) ?? []
    }

    private static func addPending(_ id: String, userId: String) {
        var ids = pendingIDs(userId)
        let entry = "\(id)|\(todayKey())"
        guard !ids.contains(where: { $0 == entry || $0.hasPrefix("\(id)|") }) else { return }
        ids.append(entry)
        if ids.count > 20 { ids = Array(ids.suffix(20)) }
        UserDefaults.standard.set(ids, forKey: pendingKey(userId))
    }

    private static func removePending(_ id: String, userId: String) {
        var ids = pendingIDs(userId)
        ids.removeAll { $0 == id || $0.hasPrefix("\(id)|") }
        UserDefaults.standard.set(ids, forKey: pendingKey(userId))
    }

    /// 只清“稍后自动清理”的旧帖，最多 5 条；今天刚发的留到任务结束再删。
    private static func cleanupOldTemporaryPosts(userId: String) async {
        var deleted = 0
        let today = todayKey()
        for entry in pendingIDs(userId) {
            guard deleted < 5 else { break }
            let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
            guard let id = parts.first, !id.isEmpty else { continue }
            if parts.count > 1, parts[1] == today { continue }
            if await deleteArticle(id) {
                removePending(id, userId: userId)
                deleted += 1
            }
        }
        guard deleted < 5 else { return }
        guard let res = try? await ZeehoClient.shared.get(
            "\(base)/community/mineArticleInfo",
            query: ["userId": userId, "page": "1", "pageSize": "20"]
        ) else { return }
        for item in articleList(res["data"]) {
            guard deleted < 5 else { break }
            let text = "\(item["postcontent"] ?? item["content"] ?? item["postContent"] ?? "")"
            guard text.contains("稍后自动清理") else { continue }
            let when = "\(item["createDate"] ?? item["createTime"] ?? item["updateDate"] ?? "")"
            guard dayKey(when) != today else { continue }
            guard let id = idOf(item, keys: ["articleId", "articleID", "tuuid", "uuid", "postId", "id"]) else { continue }
            if await deleteArticle(id) {
                removePending(id, userId: userId)
                deleted += 1
            }
        }
    }

    static func doneFromIntegral(userId: String) async -> Bool {
        guard let res = try? await ZeehoClient.shared.get(
            "\(mine)/integral/getByUserId",
            query: ["userId": userId, "page": "1", "pageSize": "30"]
        ) else { return false }
        let list = integralList(res["data"])
        let today = todayKey()
        var post = false, like = false, share = false
        for item in list {
            let name = "\(item["name"] ?? item["integralName"] ?? item["ruleName"] ?? item["title"] ?? "")"
            let remarks = "\(item["remarks"] ?? "")"
            if (name + remarks).contains("社区任务") { return true }
            let when = "\(item["createDate"] ?? item["updateDate"] ?? item["createTime"] ?? "")"
            let key = dayKey(when)
            let todayHit = key == today || (quotaFull(remarks) && (key == nil || key == today))
            guard todayHit else { continue }
            if name.contains("发帖") || name.contains("帖子") || name.contains("发布") { post = true }
            else if name.contains("点赞") { like = true }
            else if name.contains("分享") { share = true }
            if quotaFull(remarks) { return true }
        }
        // 今天已经拿过发帖分，就视为做过，绝不再 create
        return post || (like && share)
    }

    /// 我的帖子里今天已经有文，同样视为已发过
    static func postedToday(userId: String) async -> Bool {
        guard let res = try? await ZeehoClient.shared.get(
            "\(base)/community/mineArticleInfo",
            query: ["userId": userId, "page": "1", "pageSize": "10"]
        ) else { return false }
        let list: [[String: Any]]
        if let arr = res["data"] as? [[String: Any]] {
            list = arr
        } else if let map = res["data"] as? [String: Any] {
            list = (map["list"] as? [[String: Any]]) ?? (map["records"] as? [[String: Any]]) ?? []
        } else {
            list = []
        }
        let today = todayKey()
        return list.contains { item in
            let when = "\(item["createDate"] ?? item["createTime"] ?? item["updateDate"] ?? "")"
            guard dayKey(when) == today else { return false }
            let text = "\(item["postcontent"] ?? item["content"] ?? item["postContent"] ?? "")"
            return text.contains("生尽欢") || text.isEmpty == false
        }
    }

    /// remarks 形如「每日上限1次  (1/1)」表示今日额度已用完
    private static func quotaFull(_ remarks: String) -> Bool {
        guard let match = remarks.range(of: #"\(\s*(\d+)\s*/\s*(\d+)\s*\)"#, options: .regularExpression) else {
            return false
        }
        let inner = String(remarks[match]).filter { $0.isNumber || $0 == "/" }
        let parts = inner.split(separator: "/")
        guard parts.count == 2, let used = Int(parts[0]), let cap = Int(parts[1]), cap > 0 else {
            return false
        }
        return used >= cap
    }

    private static func integralList(_ data: Any?) -> [[String: Any]] {
        if let list = data as? [[String: Any]] { return list }
        guard let map = data as? [String: Any] else { return [] }
        if let list = map["list"] as? [[String: Any]] { return list }
        for value in map.values {
            guard let list = value as? [[String: Any]], let first = list.first else { continue }
            if first["integralNumber"] != nil || first["remarks"] != nil || first["integralType"] != nil {
                return list
            }
        }
        return []
    }

    private static func firstID(_ data: Any?, keys: [String] = ["postId", "postid", "uuid", "tuuid", "id", "articleId"]) -> String? {
        let item: [String: Any]?
        if let list = data as? [[String: Any]] {
            item = list.first
        } else if let map = data as? [String: Any] {
            if let list = map["list"] as? [[String: Any]] ?? map["records"] as? [[String: Any]] {
                item = list.first
            } else {
                item = map
            }
        } else {
            item = nil
        }
        guard let item else { return nil }
        for key in keys {
            let text = "\(item[key] ?? "")".trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, text != "<null>" { return text }
        }
        return nil
    }

    private static func ownPostID(_ data: Any?, userId: String) -> String? {
        let list: [[String: Any]]
        if let array = data as? [[String: Any]] {
            list = array
        } else if let map = data as? [String: Any] {
            list = (map["list"] as? [[String: Any]]) ?? (map["records"] as? [[String: Any]]) ?? []
        } else {
            list = []
        }
        let own = list.first { item in
            let uid = "\(item["userId"] ?? item["createBy"] ?? item["uid"] ?? "")"
            return uid == userId
        }
        return firstID(own)
    }

    // MARK: - 单条主动任务（对齐新版 CouiTaskSingleRunner）
    // 1023 发帖 / 1026 点赞 / 1024 分享；其余任务没有可调用的完成接口，页面不给执行入口。

    /// 广场最新帖：点赞/分享都拿它当目标。
    static func squarePostId() async -> String? {
        guard let res = try? await ZeehoClient.shared.get(
            "\(base)/community/qbTzInfoNewV2",
            query: ["postModule": "1", "slidingType": "0", "page": "1", "pageSize": "20"]
        ) else { return nil }
        let code = ZeehoClient.codeString(res["code"])
        guard code.isEmpty || code == "10000" else { return nil }
        for item in articleList(res["data"]) {
            if let id = idOf(item) { return id }
        }
        return nil
    }

    /// 点赞内容：广场最新帖 → likeFavoriteInfo。
    static func likeFromSquare() async -> Result {
        await lock.run {
            guard let postId = await squarePostId() else {
                return Result(success: false, summary: "点赞:广场没有可用的帖子")
            }
            do {
                let res = try await ZeehoClient.shared.post(
                    "\(base)/socialCommu/likeFavoriteInfo",
                    body: ["postId": postId, "kindFlag": "0"]
                )
                let ok = ZeehoClient.codeString(res["code"]) == "10000"
                return Result(success: ok, summary: ok ? "点赞:OK" : "点赞:\(ZeehoClient.errorText(res) ?? "FAIL")")
            } catch {
                return Result(success: false, summary: "点赞:\(error.localizedDescription)")
            }
        }
    }

    /// 分享内容：广场最新帖 → article/share/{id} + integral/adjustByShare。
    static func shareFromSquare() async -> Result {
        await lock.run {
            guard let postId = await squarePostId() else {
                return Result(success: false, summary: "分享:广场没有可用的帖子")
            }
            do {
                let res = try await ZeehoClient.shared.put("\(base)/article/share/\(postId)")
                guard ZeehoClient.codeString(res["code"]) == "10000" else {
                    return Result(success: false, summary: "分享:\(ZeehoClient.errorText(res) ?? "FAIL")")
                }
                _ = try? await ZeehoClient.shared.get("\(mine)/integral/adjustByShare")
                return Result(success: true, summary: "分享:OK")
            } catch {
                return Result(success: false, summary: "分享:\(error.localizedDescription)")
            }
        }
    }

    /// 每日首次发帖：用设置里的文案发一条，按开关决定发完要不要删。
    static func publish(content: String, userId: String, deleteAfter: Bool) async -> Result {
        await lock.run {
            guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return Result(success: false, summary: "发帖:文案为空")
            }
            if isDoneToday(userId: userId) {
                return Result(success: true, summary: "发帖:今日已完成")
            }
            if await postedToday(userId: userId) {
                return Result(success: true, summary: "发帖:今日已有动态")
            }
            do {
                let create = try await ZeehoClient.shared.post(
                    "\(base)/commonArticle",
                    body: [
                        "postSubInfo": ["topicList": []],
                        "topicid": "",
                        "postcontent": content,
                    ]
                )
                let code = ZeehoClient.codeString(create["code"])
                guard code == "10000" else {
                    return Result(success: false, summary: "发帖:\(ZeehoClient.errorText(create) ?? code)")
                }
                var postId = firstID(create["data"])
                if postId == nil { postId = await todayPost(userId: userId)?.id }
                if let postId {
                    addPending(postId, userId: userId)
                    if deleteAfter {
                        try? await Task.sleep(nanoseconds: 800_000_000)
                        if await deleteArticle(postId) {
                            removePending(postId, userId: userId)
                        }
                    }
                }
                return Result(success: true, summary: "发帖:OK")
            } catch {
                return Result(success: false, summary: "发帖:\(error.localizedDescription)")
            }
        }
    }
}

/// 串行执行发帖，避免小组件刷新和页面同步同时 create
private actor CommunityTaskLock {
    func run(_ body: @Sendable () async -> CommunityTask.Result) async -> CommunityTask.Result {
        await body()
    }
}
