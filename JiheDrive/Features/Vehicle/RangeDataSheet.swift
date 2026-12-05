import SwiftUI

/// 本地续航数据：保存片段、查看学习进度、导出 CSV。
struct RangeDataSheet: View {
    @ObservedObject var store: RangeEstimateStore
    @ObservedObject var bms: BMSLiveStore
    let saveCurrent: () -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var notice: String?

    private var recentRecords: [RangeTripSample] {
        Array(store.records.suffix(30).reversed())
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Label(bms.isFresh ? "BMS 已连接" : "BMS 未连接",
                              systemImage: bms.isFresh ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(bms.isFresh ? Theme.green : Theme.orange)
                        Spacer()
                        Text("\(store.sampleCount) 段")
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(store.isPrecise
                                 ? "已完成 \(fmt(store.sampleSoc / 100, 1)) 次电池循环"
                                 : "电池循环学习")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(Int(store.cycleProgress * 100))% / 100%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.secondary)
                        }
                        ProgressView(value: min(1, store.cycleProgress))
                            .tint(store.isPrecise ? Theme.green : Theme.orange)
                        Text(store.isPrecise
                             ? "已满 1 次循环：现在用本地保存的多次放电数据加权计算满电续航，样本越多越准确。"
                             : "至少累计下降 100% 电量（约 1 次完整电池循环），才会给出精准预估。当前累计 \(fmt(store.sampleSoc, 0))%。")
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("学习进度")
                }

                Section {
                    Button {
                        let saved = saveCurrent()
                        notice = saved
                            ? "已将当前片段写入本地 JSON / CSV，并自动写入系统钥匙串备份。"
                            : "没有新的可保存里程或电量变化。先骑约 0.2 km、电量下降 0.5% 以上再试。"
                    } label: {
                        Label("保存当前数据到本地", systemImage: "square.and.arrow.down")
                    }

                    if let url = store.csvFileURL,
                       FileManager.default.fileExists(atPath: url.path) {
                        ShareLink(item: url) {
                            Label("导出 CSV 数据", systemImage: "square.and.arrow.up")
                        }
                        Text(url.lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                    }
                    if let url = store.jsonFileURL,
                       FileManager.default.fileExists(atPath: url.path) {
                        ShareLink(item: url) {
                            Label("导出 JSON 备份", systemImage: "doc.badge.arrow.up")
                        }
                    }
                } header: {
                    Text("本地文件")
                } footer: {
                    Text("数据保存在系统「文件」App › 极核carplay › RangeData。JSON 用于 App 复算，CSV 可直接用表格软件分析。删除 App 会清空这个文件夹，但下面的钥匙串备份会自动恢复；也可以把 JSON 导出到 Chrome 文件夹做第二份备份。")
                }

                Section {
                    HStack {
                        Label("自动备份", systemImage: "key.fill")
                        Spacer()
                        Text(store.lastBackupAt == nil ? "等待保存" : "已开启")
                            .font(.caption)
                            .foregroundStyle(store.lastBackupAt == nil ? Theme.orange : Theme.green)
                    }
                    if let last = store.lastBackupAt {
                        Text("上次备份：\(dateText(last))")
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                    }
                    Button {
                        let ok = store.backupNow()
                        notice = ok ? "已把当前续航历史写入系统钥匙串。" : store.backupMessage
                    } label: {
                        Label("立即备份到系统钥匙串", systemImage: "key.fill")
                    }
                    Button {
                        let count = store.restoreFromPersistedStore()
                        notice = count > 0
                            ? "已恢复 \(count) 段历史续航数据。"
                            : "钥匙串和本地文件里都没有可恢复的历史数据。"
                    } label: {
                        Label("检查并恢复历史数据", systemImage: "arrow.counterclockwise")
                    }
                    Text(store.backupMessage)
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                    Text("删除 App 会清空「文件」App 里的 RangeData 文件夹，但 iOS 不会删除系统钥匙串。每次保存片段都会自动写一份钥匙串备份；重装新版本后打开 App 会自动恢复历史数据。")
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("重装保护")
                }

                Section {
                    if recentRecords.isEmpty {
                        Text("还没有保存的放电片段。连接 BMS 后正常骑行，电量每下降约 2% 会自动保存一段。")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                    } else {
                        ForEach(recentRecords) { sample in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(dateText(sample.startAt))
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondary)
                                    Spacer()
                                    Text("\(fmt(sample.distanceKm, 1)) km")
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                }
                                HStack(spacing: 10) {
                                    Text("电量 −\(fmt(sample.socDrop, 1))%")
                                    Text("\(fmt(sample.kmPerPercent, 2)) km/%")
                                    Spacer()
                                    Text(sample.source == "manual" ? "手动保存" : "自动保存")
                                }
                                .font(.caption2)
                                .foregroundStyle(Theme.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("已保存的片段")
                } footer: {
                    if store.records.count > recentRecords.count {
                        Text("这里显示最近 \(recentRecords.count) 段，完整数据在 CSV 文件中。")
                    }
                }
            }
            .navigationTitle("本地续航数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .alert("本地数据", isPresented: Binding(
                get: { notice != nil },
                set: { if !$0 { notice = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(notice ?? "")
            }
        }
    }

    private func fmt(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
