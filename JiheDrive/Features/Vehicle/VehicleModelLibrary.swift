import Foundation
import SwiftUI

/// 车模库条目，对应 lswlc33/zeeho-3d-models 的 models/pic3d.json。
struct VehicleLibraryModel: Identifiable, Equatable {
    let id: String
    let name: String
    let file: String
    let size: Int
    let note: String

    var isThirdParty: Bool { note.contains("第三方") }

    var sizeText: String {
        guard size > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    /// jsDelivr 主线路，raw.githubusercontent.com 兜底；两个地址都指向同一个 GLB。
    var downloadURLs: [URL] {
        let name = file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file
        let primary = "https://cdn.jsdelivr.net/gh/lswlc33/zeeho-3d-models@main/models/pic3d/\(name)"
        let backup = "https://raw.githubusercontent.com/lswlc33/zeeho-3d-models/main/models/pic3d/\(name)"
        return [URL(string: primary), URL(string: backup)].compactMap { $0 }
    }
}

/// 每台车单独记住选中的车模；没选时继续走车辆接口返回的原车模型。
@MainActor
final class VehicleModelLibrary: ObservableObject {
    static let shared = VehicleModelLibrary()

    @Published private(set) var models: [VehicleLibraryModel] = VehicleModelLibrary.fallbackModels
    @Published private(set) var isRefreshing = false
    /// 选择变化计数，首页据此重新加载 3D。
    @Published private(set) var revision = 0

    private let selectionKey = "vehicle.modelLibrary.selection.v1"
    private let manifestURL = URL(string: "https://cdn.jsdelivr.net/gh/lswlc33/zeeho-3d-models@main/models/pic3d.json")!
    private var didLoadRemoteManifest = false

    private init() { loadRemoteManifestIfNeeded() }

    // MARK: - 选择

    func selectedModel(for vin: String) -> VehicleLibraryModel? {
        guard let id = selections[vin] else { return nil }
        return models.first { $0.id == id }
    }

    func isUsingLibraryModel(vin: String) -> Bool {
        selectedModel(for: vin) != nil
    }

    func select(_ model: VehicleLibraryModel?, vin: String) {
        guard !vin.isEmpty else { return }
        var map = selections
        if let model {
            map[vin] = model.id
        } else {
            map.removeValue(forKey: vin)
        }
        UserDefaults.standard.set(map, forKey: selectionKey)
        revision += 1
    }

    private var selections: [String: String] {
        (UserDefaults.standard.dictionary(forKey: selectionKey) as? [String: String]) ?? [:]
    }

    // MARK: - 文件

    func cachedFile(for model: VehicleLibraryModel) -> URL? {
        for url in model.downloadURLs {
            if let file = GLBModelStore.existing(for: url) { return file }
        }
        return nil
    }

    /// 先找缓存，再按主线路/备用线路依次下载。调用方负责确认 VIN 和选择没有变化。
    func file(for model: VehicleLibraryModel) async throws -> URL {
        if let cached = cachedFile(for: model) { return cached }
        var lastError: Error = URLError(.cannotFindHost)
        for url in model.downloadURLs {
            do {
                return try await GLBModelStore.localFile(for: url)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - 清单

    func refreshManifestIfNeeded() async {
        guard !didLoadRemoteManifest else { return }
        await refreshManifest()
    }

    func refreshManifest() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            var request = URLRequest(url: manifestURL)
            request.timeoutInterval = 25
            request.cachePolicy = .reloadRevalidatingCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
            if let parsed = Self.parseManifest(data), !parsed.isEmpty {
                models = parsed
                didLoadRemoteManifest = true
            }
        } catch {
            // 网络不可用时保留内置清单，车模仍可下载（主线路失败会走备用线路）。
        }
    }

    private func loadRemoteManifestIfNeeded() {
        Task { [weak self] in
            await self?.refreshManifestIfNeeded()
        }
    }

    private static func parseManifest(_ data: Data) -> [VehicleLibraryModel]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return nil }
        let parsed: [VehicleLibraryModel] = items.compactMap { item in
            guard let id = item["id"] as? String,
                  let name = item["name"] as? String,
                  let file = item["file"] as? String else { return nil }
            let size = item["size"] as? Int ?? 0
            let note = item["note"] as? String ?? ""
            return VehicleLibraryModel(id: id, name: name, file: file, size: size, note: note)
        }
        return parsed
    }

    /// 内置清单与仓库 pic3d.json 保持一致，保证第一次打开无网也能看到车模列表。
    private static let fallbackModels: [VehicleLibraryModel] = [
        VehicleLibraryModel(id: "ae2pro-zh1600dt-4", name: "AE2 Pro ZH1600DT-4", file: "AE2-Pro-ZH1600DT-4.glb", size: 8322980, note: "AE2 Pro 银灰"),
        VehicleLibraryModel(id: "ae3pro-zh1300dt-6", name: "AE3 Pro ZH1300DT-6", file: "AE3-Pro-ZH1300DT-6.glb", size: 7069348, note: "AE3 Pro 白色"),
        VehicleLibraryModel(id: "ae4max2plus-zh3500dt-2-gray", name: "AE4 MAX2+ ZH3500DT-2", file: "AE4-MAX2plus-ZH3500DT-2-gray.glb", size: 6236644, note: "AE4 MAX2+ 灰色"),
        VehicleLibraryModel(id: "ae4max2plus-zh3500dt-2-black", name: "AE4 MAX2+ ZH3500DT-2（黑）", file: "AE4-MAX2plus-ZH3500DT-2-black.glb", size: 6246188, note: "AE4 MAX2+ 黑色"),
        VehicleLibraryModel(id: "ae4max2plus-zh3500dt-2a", name: "AE4 MAX2+ ZH3500DT-2A", file: "AE4-MAX2plus-ZH3500DT-2A.glb", size: 6226708, note: "AE4 MAX2+ 银灰"),
        VehicleLibraryModel(id: "ae4max2", name: "AE4 MAX2+（旧版）", file: "AE4-MAX2plus.glb", size: 6226468, note: "AE4 MAX2+ 紫色"),
        VehicleLibraryModel(id: "ae6pro-zh4000dt-2a", name: "AE6 Pro ZH4000DT-2A", file: "AE6-Pro-ZH4000DT-2A.glb", size: 11037300, note: "AE6 Pro 银灰"),
        VehicleLibraryModel(id: "ae8", name: "AE8", file: "AE8.glb", size: 12922740, note: "AE8 银白"),
        VehicleLibraryModel(id: "gugugaga", name: "咕咕嘎嘎（企鹅装）", file: "gugugaga.glb", size: 9657100, note: "第三方 企鹅装"),
        VehicleLibraryModel(id: "deepseek-fumo", name: "DeepSeek 玩偶（女仆装）", file: "deepseek-fumo.glb", size: 1227456, note: "第三方 女仆装")
    ]
}

/// 车模库选择页：选中后首页的 3D 车模立即换成这份模型，并缓存到本机。
struct VehicleModelPickerSheet: View {
    @ObservedObject var library: VehicleModelLibrary
    let vin: String
    let vehicleName: String

    @Environment(\.dismiss) private var dismiss

    private var current: VehicleLibraryModel? { library.selectedModel(for: vin) }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    currentCard
                    originalCard

                    HStack {
                        Text("车模库")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.label)
                        if library.isRefreshing {
                            ProgressView().scaleEffect(0.7)
                        }
                        Spacer(minLength: 0)
                        Text("\(library.models.count) 款")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.tertiary)
                    }
                    .padding(.top, 4)

                    ForEach(library.models) { model in
                        modelRow(model)
                    }

                    Text("车模来自 lswlc33/zeeho-3d-models。首次选择会下载并缓存在本机；官方模型支持原车灯光与坐垫，“第三方”模型只做外观展示。\n咕咕嘎嘎 © planktonfun · CC-BY-4.0；DeepSeek 玩偶 © xunbile · CC-BY-4.0。")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                        .padding(.bottom, 20)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("车模库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await library.refreshManifest() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(library.isRefreshing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task { await library.refreshManifestIfNeeded() }
    }

    private var currentCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "cube.transparent")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Theme.brand)
                .frame(width: 46, height: 46)
                .background(Circle().fill(Theme.brand.opacity(0.10)))
            VStack(alignment: .leading, spacing: 4) {
                Text(vehicleName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Text(current == nil ? "当前：原车模型" : "当前：\(current?.name ?? "")")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
    }

    private var originalCard: some View {
        Button {
            library.select(nil, vin: vin)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "car.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.surfaceAlt))
                VStack(alignment: .leading, spacing: 3) {
                    Text("原车模型")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    Text("恢复车辆接口返回的模型；没有 3D 时显示官方车图")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: current == nil ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(current == nil ? Theme.brand : Theme.tertiary.opacity(0.45))
            }
            .padding(13)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(current == nil ? Theme.surface : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(current == nil ? Theme.brand.opacity(0.35) : Theme.separator.opacity(0.5), lineWidth: 0.8))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
    }

    private func modelRow(_ model: VehicleLibraryModel) -> some View {
        let selected = current?.id == model.id
        return Button {
            library.select(model, vin: vin)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: model.isThirdParty ? "teddybear.fill" : "motorcycle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(model.isThirdParty ? Theme.orange : Theme.brand)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill((model.isThirdParty ? Theme.orange : Theme.brand).opacity(0.10)))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.label)
                            .lineLimit(1)
                        Text(model.isThirdParty ? "第三方" : "官方")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(model.isThirdParty ? Theme.orange : Theme.green)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill((model.isThirdParty ? Theme.orange : Theme.green).opacity(0.10)))
                    }
                    HStack(spacing: 8) {
                        if !model.note.isEmpty {
                            Text(model.note)
                                .lineLimit(1)
                        }
                        if !model.sizeText.isEmpty {
                            Text(model.sizeText)
                        }
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.tertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selected ? Theme.brand : Theme.tertiary.opacity(0.45))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(selected ? Theme.brand.opacity(0.35) : Theme.separator.opacity(0.5), lineWidth: 0.8))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
    }
}
