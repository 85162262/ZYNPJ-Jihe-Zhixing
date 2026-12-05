import Foundation
import UIKit
import UniformTypeIdentifiers
import WebKit

/// 离线 `.zapp` 扩展包的清单。目录形式：
/// `MyApp.zapp/manifest.json` + `index.html` + 资源文件。
struct ZappManifest: Codable {
    let id: String
    let name: String
    let version: String
    let entry: String?
    let icon: String?
    let description: String?
}

struct InstalledZapp: Identifiable {
    let manifest: ZappManifest
    let directory: URL
    var id: String { manifest.id }
}

/// 应用商店的本机安装目录。目前只接受文件夹形式的 `.zapp`，
/// 这样在“文件”App 里把目录改名为 `xxx.zapp` 就能直接导入；
/// zip 解包后续再补，避免在没有格式说明时猜错包结构。
final class ZappStore {
    static let shared = ZappStore()

    private let fileManager = FileManager.default
    private let root: URL
    private(set) var installed: [InstalledZapp] = []

    private init() {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        root = base.appendingPathComponent("ZYNPGApps", isDirectory: true)
        try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    var installRoot: URL { root }

    func reload() {
        let urls = (try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        installed = urls.compactMap { url in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
            let manifestURL = url.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(ZappManifest.self, from: data) else { return nil }
            return InstalledZapp(manifest: manifest, directory: url)
        }.sorted { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
    }

    func importPackage(from url: URL) throws -> InstalledZapp {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let manifestURL = url.appendingPathComponent("manifest.json")
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(ZappManifest.self, from: data)
        let id = manifest.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty,
              id.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            throw ZappStoreError.invalidManifest("manifest.json 的 id 只能包含字母、数字、点、下划线和短横线")
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ZappStoreError.invalidManifest("manifest.json 缺少 name")
        }

        let destination = root.appendingPathComponent(id, isDirectory: true)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: url, to: destination)
        reload()
        guard let zapp = installed.first(where: { $0.manifest.id == id }) else {
            throw ZappStoreError.invalidManifest("导入后未找到 manifest.json")
        }
        return zapp
    }

    func delete(_ zapp: InstalledZapp) throws {
        try fileManager.removeItem(at: zapp.directory)
        reload()
    }
}

enum ZappStoreError: LocalizedError {
    case invalidManifest(String)

    var errorDescription: String? {
        switch self {
        case .invalidManifest(let reason): return reason
        }
    }
}

/// 导入 `.zapp` 文件夹。作为独立 delegate 持有，避免和证书导入的
/// UIDocumentPickerDelegate 混在一起。
final class ZappImportCoordinator: NSObject, UIDocumentPickerDelegate {
    static let shared = ZappImportCoordinator()

    private var completion: ((Result<InstalledZapp, Error>) -> Void)?

    func present(from controller: UIViewController,
                 completion: @escaping (Result<InstalledZapp, Error>) -> Void) {
        self.completion = completion
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        controller.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        do {
            completion?(.success(try ZappStore.shared.importPackage(from: url)))
        } catch {
            completion?(.failure(error))
        }
        completion = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion = nil
    }
}

/// 在本机预览扩展的入口 HTML。仪表端渲染扩展需要额外的 PXC 页面协议，
/// 这里先把“安装后能打开”做完整，后续再把同一入口接到 AppScreenHost。
final class ZappPreviewController: UIViewController {
    private let zapp: InstalledZapp

    init(zapp: InstalledZapp) {
        self.zapp = zapp
        super.init(nibName: nil, bundle: nil)
        title = zapp.manifest.name
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let web = WKWebView(frame: .zero)
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.topAnchor.constraint(equalTo: view.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let rawEntry = zapp.manifest.entry ?? "index.html"
        let entry = rawEntry.split(separator: "?").first.map(String.init) ?? rawEntry
        let root = zapp.directory.standardizedFileURL
        let file = root.appendingPathComponent(entry).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/") else {
            web.loadHTMLString("<h3>入口路径不合法</h3>", baseURL: nil)
            return
        }
        web.loadFileURL(file, allowingReadAccessTo: root)
    }
}
