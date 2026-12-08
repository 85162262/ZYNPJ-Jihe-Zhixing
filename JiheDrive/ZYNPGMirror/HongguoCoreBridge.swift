import Foundation

/// 进程内运行 hongguo-tv 的 Go 核心（`Frameworks/HongguoCore.a`）。
///
/// 符号用 `dlsym` 解析而不是直接声明：仓库默认不带这个静态库，
/// 未链接核心时 App 仍能正常构建，应用市场里会显示“核心未安装”，
/// 而不是一启动就崩溃。
///
/// 2.1.36：核心“运行中但连不上”是 2.1.35 的一个真实故障形态——
/// Go 的 `http.Server.Serve` 一旦因为 accept 错误提前返回，会顺手关掉
/// listener，而 Swift 这边仍拿着旧端口，之后所有请求都是 -1004。现在：
/// 启动后用 TCP 探测确认端口真的可连；探测失败先 Stop 再重开一次；
/// 运行期每 15 秒复查一次，失联自动重启；启动前把 fd 上限抬到 1024。
final class HongguoCoreBridge {
    static let shared = HongguoCoreBridge()

    enum State: Equatable {
        case unavailable
        case stopped
        case starting
        case running(Int)
        case failed(String)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }

        var title: String {
            switch self {
            case .unavailable: return "核心未安装"
            case .stopped: return "核心未启动"
            case .starting: return "核心启动中"
            case .running(let port): return "核心运行中 · \(port)"
            case .failed(let message): return message
            }
        }

        /// 面向仪表的完整原因。以前所有未就绪情况都显示同一句“红果核心未启动”，
        /// 无法区分“库没链进来”和“起了但失败”，排查时全靠猜。
        var detail: String {
            switch self {
            case .unavailable: return "红果核心未安装：Frameworks/HongguoCore.a 未链接"
            case .stopped: return "红果核心未启动"
            case .starting: return "红果核心正在启动…"
            case .running(let port): return "红果核心运行中 · 端口 \(port)"
            case .failed(let message): return "红果核心启动失败：\(message)"
            }
        }
    }

    private typealias StartFunction = @convention(c) (Int32, UnsafePointer<CChar>?) -> Int32
    private typealias StopFunction = @convention(c) () -> Void

    private let startFunction: StartFunction?
    private let stopFunction: StopFunction?

    private let lock = NSLock()
    private let timerLock = NSLock()
    private var stateStorage: State = .stopped
    private var portStorage = 0
    private var starting = false
    /// `start` 进行中时进来的调用者：启动结束后统一回调，避免第二个调用者
    /// 直接拿到 `.starting` 而当次操作就失败。
    private var waiters: [(State) -> Void] = []
    private var watchdog: DispatchSourceTimer?

    /// 核心启动 / 重启 / 失联都写进 App 日志，实车排查不必再猜端口。
    var onLog: ((String) -> Void)?

    private init() {
        let handle = dlopen(nil, RTLD_NOW)
        startFunction = Self.resolve(handle, "HongguoCoreStart")
        stopFunction = Self.resolve(handle, "HongguoCoreStop")
        if startFunction == nil || stopFunction == nil {
            stateStorage = .unavailable
        }
    }

    var state: State {
        lock.lock(); defer { lock.unlock() }
        return stateStorage
    }

    /// 静态库是否真的链进了主二进制。为 nil 说明 `-force_load` 缺失或库文件不存在。
    var symbolsResolved: Bool { startFunction != nil && stopFunction != nil }

    var port: Int {
        lock.lock(); defer { lock.unlock() }
        return portStorage
    }

    var baseURL: URL? {
        let current = port
        guard current > 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(current)")
    }

    /// 启动核心。回调固定回到主线程。
    func start(completion: ((State) -> Void)? = nil) {
        lock.lock()
        if stateStorage.isRunning {
            let current = stateStorage
            lock.unlock()
            DispatchQueue.main.async { completion?(current) }
            return
        }
        if starting {
            // 已有一次启动在跑：排队等同一个结果，不要立刻回 .starting。
            if let completion { waiters.append(completion) }
            lock.unlock()
            return
        }
        guard let startFunction else {
            stateStorage = .unavailable
            lock.unlock()
            DispatchQueue.main.async { completion?(.unavailable) }
            return
        }
        starting = true
        stateStorage = .starting
        lock.unlock()

        Self.raiseFileDescriptorLimit()
        let directory = Self.dataDirectory()
        let savedPort = UserDefaults.standard.object(forKey: "hongguoCorePort") as? Int ?? 0

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var bound = directory.withCString { startFunction(Int32(savedPort), $0) }
            var reachable = bound > 0 && Self.portIsOpen(Int(bound))
            if bound > 0 && !reachable {
                // Go 侧列表还在、端口却连不上：先彻底 Stop 让 iosCore.port 归零，
                // 再重开一次。只重开不 Stop 会被 Go 的“已在运行”分支直接顶回来。
                self?.log("红果核心：端口 \(bound) TCP 探测不通，Stop 后重开一次")
                self?.stopFunction?()
                bound = directory.withCString { startFunction(0, $0) }
                reachable = bound > 0 && Self.portIsOpen(Int(bound))
            }
            guard let self else { return }
            self.lock.lock()
            self.starting = false
            if bound > 0 && reachable {
                self.portStorage = Int(bound)
                self.stateStorage = .running(Int(bound))
                UserDefaults.standard.set(Int(bound), forKey: "hongguoCorePort")
            } else if bound > 0 {
                self.portStorage = 0
                self.stateStorage = .failed("核心已绑定端口 \(bound)，但本机 TCP 连不上")
            } else {
                self.portStorage = 0
                self.stateStorage = .failed("核心启动失败（返回码 \(bound)）")
            }
            let result = self.stateStorage
            let pending = self.waiters
            self.waiters = []
            self.lock.unlock()

            self.log("红果核心：启动结果 \(result.detail)")
            if result.isRunning {
                self.startWatchdog(port: self.port)
            } else {
                self.stopWatchdog()
            }
            DispatchQueue.main.async {
                completion?(result)
                pending.forEach { $0(result) }
            }
        }
    }

    /// 停掉核心并把状态归零。即使当前状态是 `.failed` 也调用 Go 的 Stop，
    /// 否则残留的 listener / 非零端口会让下一次 Start 直接返回旧端口。
    func stop() {
        let function = stopFunction
        function?()
        lock.lock()
        portStorage = 0
        stateStorage = .stopped
        lock.unlock()
        stopWatchdog()
    }

    /// 异步重启：Stop → Start → 等结果。
    func restart() async -> State {
        stop()
        return await withCheckedContinuation { (continuation: CheckedContinuation<State, Never>) in
            start { result in
                continuation.resume(returning: result)
            }
        }
    }

    /// 请求失败后的自愈入口：端口不通就重启并返回是否已恢复。
    func recoverIfNeeded() async -> Bool {
        let current = port
        if current > 0 && Self.portIsOpen(current) { return true }
        log("红果核心：端口 \(current) 已失联，自动重启后重试请求")
        let result = await restart()
        return result.isRunning
    }

    /// 给日志用的一次性探测：端口在、但 listener 已经没了也能查出来。
    func probeNow() -> Bool {
        let current = port
        return current > 0 && Self.portIsOpen(current)
    }

    // MARK: - 看门狗

    private func startWatchdog(port: Int) {
        stopWatchdog()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard case .running(let current) = self.state else { return }
            if !Self.portIsOpen(current) {
                self.log("红果核心：端口 \(current) 看门狗探测失败，自动重启")
                Task { _ = await self.restart() }
            }
        }
        timerLock.lock()
        watchdog = timer
        timerLock.unlock()
        timer.resume()
    }

    private func stopWatchdog() {
        timerLock.lock()
        let timer = watchdog
        watchdog = nil
        timerLock.unlock()
        timer?.cancel()
    }

    private func log(_ message: String) {
        onLog?(message)
    }

    // MARK: - 探测

    /// 直接 TCP connect 127.0.0.1:port。比 URLSession 更能区分
    /// “核心没在监听”和“URLSession 层被代理 / ATS 拦住”。
    private static func portIsOpen(_ port: Int) -> Bool {
        guard port > 0, port < 65_536 else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    /// iOS 的默认 fd 上限对“CarPlay + 视频 + Go 核心 + WebKit”这套负载偏低，
    /// fd 打满时 Go 的 accept 会直接失败并让 Serve 退出。启动前尽量抬高。
    private static func raiseFileDescriptorLimit() {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return }
        let target = min(limit.rlim_max, 1024)
        guard limit.rlim_cur < target else { return }
        limit.rlim_cur = target
        _ = setrlimit(RLIMIT_NOFILE, &limit)
    }

    private static func resolve<T>(_ handle: UnsafeMutableRawPointer?, _ name: String) -> T? {
        guard let handle, let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: T.self)
    }

    private static func dataDirectory() -> String {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.temporaryDirectory
        let directory = base.appendingPathComponent("hongguo-core", isDirectory: true)
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.path
    }
}
