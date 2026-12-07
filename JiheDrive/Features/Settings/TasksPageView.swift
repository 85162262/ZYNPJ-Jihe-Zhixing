import SwiftUI

/// 「任务」页：对齐新版客户端的 CouiTasksPage（汇总卡 + 一键执行 / 任务列表 / 日志）。
struct TasksPageView: View {
    let nickname: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var center = TaskCenter()
    @StateObject private var signin = SigninStore.shared

    @AppStorage("tasks.postContent") private var postContent = ""
    @AppStorage("tasks.intervalMs") private var intervalMs = 2000
    @AppStorage("tasks.deleteAfterPost") private var deleteAfterPost = true
    @AppStorage("tasks.showPassive") private var showPassive = false

    @State private var showSettings = false
    @State private var confirmRunAll = false

    var body: some View {
        SheetShell(title: "任务", subtitle: "签到 + 积分任务", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    summaryCard
                    taskList
                    logCard
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .refreshable { await center.refresh() }
        }
        .sheetChrome(detents: [.large])
        .task { await center.refresh() }
        .sheet(isPresented: $showSettings) {
            TaskSettingsPage(nickname: nickname)
        }
        .alert("确认一键执行？", isPresented: $confirmRunAll) {
            Button("取消", role: .cancel) {}
            Button("执行") {
                Task {
                    await center.runAll(
                        content: actualContent,
                        interval: Double(intervalMs) / 1000,
                        deleteAfterPost: deleteAfterPost
                    )
                }
            }
        } message: {
            Text("将发帖：\(actualContent)\n随后签到、点赞、分享，满 30 天时开盲盒。")
        }
    }

    // MARK: - 汇总卡

    private var summaryCard: some View {
        AppleCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(nickname)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.label)
                            .lineLimit(1)
                        Text("总积分 \(center.totalPoints) · 待完成 \(center.pendingCount) 项")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 16) {
                        Button {
                            Task { await center.refresh() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.secondary)
                        }
                        .disabled(center.running)
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                }

                Button {
                    confirmRunAll = true
                } label: {
                    HStack(spacing: 6) {
                        if center.running {
                            ProgressView().tint(Color(hex: 0x2A2140))
                        }
                        Text(center.running ? "执行中…" : "一键执行")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .foregroundStyle(Color(hex: 0x2A2140))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Capsule().fill(Color(hex: 0xC6B4F2)))
                }
                .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
                .disabled(center.running)
            }
        }
    }

    // MARK: - 任务列表

    private var taskList: some View {
        VStack(alignment: .leading, spacing: 20) {
            if center.loading && !center.loadedOnce {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                signinRow
                ForEach(center.activeItems) { item in
                    taskRow(item)
                }
                if showPassive {
                    ForEach(center.passiveItems) { item in
                        passiveRow(item)
                    }
                }
            }
            if let error = center.error, !error.isEmpty {
                SoftBanner(text: error, icon: "exclamationmark.triangle.fill", tone: Theme.orange)
            }
        }
    }

    private var signinRow: some View {
        Button {
            Task {
                await center.runOne(
                    code: "signin",
                    content: actualContent,
                    interval: Double(intervalMs) / 1000,
                    deleteAfterPost: deleteAfterPost
                )
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("每日签到")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    statePill(signed)
                    Spacer(minLength: 8)
                    Text("—")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.tertiary)
                }
                Text("连签 \(signin.streakDays) 天 · \(signed ? "今天已签" : "今天未签")")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                Text("下次宝箱：还需签到 \(blindNeed) 天 · 预计 \(blindDate)（北京时间）")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("日期按每日连续签到估算，中断后重新计算")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.995, brightness: 0))
        .disabled(center.running)
    }

    private func taskRow(_ item: TaskCenter.Item) -> some View {
        Button {
            Task {
                await center.runOne(
                    code: item.code,
                    content: actualContent,
                    interval: Double(intervalMs) / 1000,
                    deleteAfterPost: deleteAfterPost
                )
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    statePill(item.done)
                    Spacer(minLength: 8)
                    Text(pointsText(item))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary)
                }
                if !item.remarks.isEmpty {
                    Text(item.remarks)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.995, brightness: 0))
        .disabled(center.running)
    }

    private func passiveRow(_ item: TaskCenter.Item) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(item.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                statePill(item.done)
                Spacer(minLength: 8)
                Text(pointsText(item))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.tertiary)
            }
            if !item.remarks.isEmpty {
                Text(item.remarks)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statePill(_ done: Bool) -> some View {
        Text(done ? "已完成" : "待完成")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(done ? Theme.green : Theme.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill((done ? Theme.green : Theme.orange).opacity(0.14)))
    }

    private func pointsText(_ item: TaskCenter.Item) -> String {
        guard !item.points.isEmpty, item.points != "0" else { return "—" }
        return "\(item.points)分"
    }

    // MARK: - 日志

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("日志")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Spacer()
                Button("清空") { center.clearLogs() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.green)
            }

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(center.logs) { line in
                            HStack(alignment: .top, spacing: 8) {
                                Text(Self.clock.string(from: line.at))
                                    .foregroundStyle(Theme.green)
                                Text(line.text)
                                    .foregroundStyle(tone(line.tone))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.system(size: 12, design: .monospaced))
                        }
                        Color.clear.frame(height: 1).id("log-bottom")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 210)
                .onChange(of: center.logs.count) { _ in
                    withAnimation(nil) { proxy.scrollTo("log-bottom", anchor: .bottom) }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surfaceAlt)
        )
    }

    private func tone(_ tone: TaskCenter.LogLine.Tone) -> Color {
        switch tone {
        case .ok: return Theme.label
        case .info: return Theme.secondary
        case .fail: return Theme.red
        }
    }

    // MARK: - 计算

    private var signed: Bool { signin.signedToday }

    private var blindNeed: Int {
        let days = signin.streakDays
        guard days > 0 else { return 30 }
        return days % 30 == 0 ? 30 : 30 - days % 30
    }

    private var blindDate: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let offset = max(1, blindNeed - (signed ? 0 : 1))
        let date = calendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        return Self.day.string(from: date)
    }

    private var actualContent: String {
        let trimmed = postContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let parts = calendar.dateComponents([.month, .day], from: Date())
        return "\(parts.month ?? 1)月\(parts.day ?? 1)号打卡！"
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return formatter
    }()
}

// MARK: - 任务设置（图3）

struct TaskSettingsPage: View {
    let nickname: String

    @Environment(\.dismiss) private var dismiss
    @AppStorage("tasks.postContent") private var postContent = ""
    @AppStorage("tasks.intervalMs") private var intervalMs = 2000
    @AppStorage("tasks.deleteAfterPost") private var deleteAfterPost = true
    @AppStorage("tasks.showPassive") private var showPassive = false

    var body: some View {
        SheetShell(title: "任务设置", subtitle: nickname, onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 12) {
                            Text("发帖文案（留空则按当天日期打卡）")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.label)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            TextField(defaultContent, text: $postContent)
                                .multilineTextAlignment(.trailing)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.label)
                                .padding(.horizontal, 12)
                                .frame(width: 150, height: 40)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Theme.surfaceAlt)
                                )
                        }
                        Text("默认自动生成“月日打卡”，如 \(defaultContent)；自定义文案会保持不变。")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 12) {
                            Text("步骤间隔（毫秒，防风控）")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.label)
                            Spacer(minLength: 8)
                            TextField("2000", value: $intervalMs, format: .number)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.label)
                                .padding(.horizontal, 12)
                                .frame(width: 150, height: 40)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Theme.surfaceAlt)
                                )
                        }
                        Text("每次发帖 / 点赞 / 分享之间的等待时间，太小容易触发风控。")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    settingsToggle(
                        title: "发帖后删除动态",
                        detail: "只留积分，不把社区动态刷脏",
                        isOn: $deleteAfterPost
                    )

                    settingsToggle(
                        title: "显示被动任务",
                        detail: "车主生日 / 优质图文 / 个人信息完善 / 首次绑定车辆等，没有可调用的完成接口",
                        isOn: $showPassive
                    )

                    Button {
                        dismiss()
                    } label: {
                        Text("保存")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x2A2140))
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Capsule().fill(Color(hex: 0xC6B4F2)))
                    }
                    .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
                    .padding(.top, 6)
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 16)
                .padding(.bottom, 40)
            }
        }
        .sheetChrome(detents: [.large])
    }

    private func settingsToggle(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: isOn) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.label)
            }
            .tint(Color(hex: 0xC6B4F2))
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var defaultContent: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let parts = calendar.dateComponents([.month, .day], from: Date())
        return "\(parts.month ?? 1)月\(parts.day ?? 1)号打卡！"
    }
}
