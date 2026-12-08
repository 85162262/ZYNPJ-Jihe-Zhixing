import Foundation

/// 2.1.33：会话建立耗时打分。
///
/// 只写日志、不改任何时序：从建端点开始记，每一步都打「相对上一步 +X ms / 累计 Y s」，
/// 下次实车日志能一眼看出 12 秒里到底哪一段吃掉了时间，不用再靠秒级时间戳猜。
enum CarPlayTimeline {
    private static let lock = NSLock()
    private static var start: TimeInterval?
    private static var last: TimeInterval?

    /// 新一次投屏尝试开始时调用。
    static func reset() {
        lock.lock()
        start = ProcessInfo.processInfo.systemUptime
        last = start
        lock.unlock()
    }

    /// 打一个节点。没调用过 reset 时以第一次 mark 作为起点。
    static func mark(_ label: String, log: ((String) -> Void)?) {
        guard let log else { return }
        lock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        if start == nil { start = now }
        let origin = start ?? now
        let previous = last ?? now
        last = now
        lock.unlock()
        let step = (now - previous) * 1000
        let total = (now - origin) * 1000
        log(String(format: "耗时 %@：+%.0f ms（累计 %.2f s）", label, step, total / 1000))
    }
}
