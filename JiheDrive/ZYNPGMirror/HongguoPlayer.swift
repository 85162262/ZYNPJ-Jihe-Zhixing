import AVFoundation
import CoreVideo
import QuartzCore

/// 用 AVPlayer 播放 Go 核心给出的本地地址，并把解码后的帧取出来交给仪表推流。
///
/// 不走 `AVPlayerLayer`：仪表需要的是 `CVPixelBuffer`，所以用
/// `AVPlayerItemVideoOutput` 直接拉帧，避免多一次截图。
///
/// 2.1.24：iOS 把 App 送进后台/锁屏后，`AVPlayerItemVideoOutput` 不再出帧
/// （视频解码跟着屏幕刷新走，没有可见画面就没有解码需求），
/// `copyFrame()` 只能一直回退到 `lastFrame`，仪表上就定格。
/// 所以后台改用 `AVAssetReader` 自己按墙钟节奏解 BGRA 帧，前台再切回 AVPlayer。
final class HongguoPlayer {
    private let player = AVPlayer()
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    private var item: AVPlayerItem?
    private var currentURL: URL?
    private var endObserver: NSObjectProtocol?
    private var progressObserver: Any?
    private var statusObservation: NSKeyValueObservation?

    /// 后台取帧器（`AVAssetReader`）。只在 App 不在前台且正在播放时存在。
    private var backgroundReader: HongguoFrameReader?
    private var isInBackground = false
    private var backgroundDelivered = false
    var onLog: ((String) -> Void)?

    private(set) var isPlaying = false
    /// 播放器真的进入 playing（而不是刚调了 play() 还在缓冲）。
    private(set) var isActuallyPlaying = false
    /// 已经解出过至少一帧。历史记录以它为准：真正看到画面才算“看过”。
    private(set) var hasDeliveredFrames = false
    /// 最近一帧解码画面。渲染 tick（30fps）与视频帧率不同步时，
    /// `hasNewPixelBuffer` 会有大量空档；空档时回退到这一帧，避免画面
    /// 被「等待画面」覆盖造成闪烁。
    private var lastFrame: CVPixelBuffer?

    var onEnded: (() -> Void)?
    var onFailed: ((String) -> Void)?
    /// 播放中每 10 秒回调一次当前集内位置与时长，宿主据此保存进度。
    /// `AVPlayer` 的周期观察只在真正播放时触发，暂停 / 卡住时不会来。
    var onProgress: ((Double, Double) -> Void)?

    var currentTime: Double {
        if let backgroundReader, backgroundReader.isRunning {
            return backgroundReader.currentTime
        }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : 0
    }

    var duration: Double {
        guard let duration = item?.duration.seconds, duration.isFinite else { return 0 }
        return max(0, duration)
    }

    var progress: Double {
        let total = duration
        guard total > 0 else { return 0 }
        return min(1, max(0, currentTime / total))
    }

    init() {
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = true
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            // 只记录真实状态；`isPlaying` 是用户的意图（暂停 / 继续），不能被缓冲卡住改写，
            // 否则卡顿恢复后 SET 就再也暂停不了。
            let playing = player.timeControlStatus == .playing
            DispatchQueue.main.async { [weak self] in
                self?.isActuallyPlaying = playing
            }
        }
    }

    /// - Parameter startAt: 续播位置（秒）。大于 0 时先定位到该处再起播。
    func load(url: URL, autoplay: Bool, startAt seconds: Double = 0) {
        stop()
        hasDeliveredFrames = false
        currentURL = url
        let newItem = AVPlayerItem(url: url)
        newItem.preferredForwardBufferDuration = 8
        newItem.add(output)
        item = newItem
        player.replaceCurrentItem(with: newItem)

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: newItem, queue: .main
        ) { [weak self] _ in
            self?.isPlaying = false
            self?.onEnded?()
        }
        progressObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 10, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            guard let self else { return }
            let position = time.seconds
            self.onProgress?(position.isFinite ? max(0, position) : 0, self.duration)
        }

        guard autoplay else { return }
        isPlaying = true
        let resume = seconds.isFinite && seconds > 0.5
        let target = CMTime(seconds: resume ? seconds : 0, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            // 定位期间用户可能已经按了暂停，那就不要再自己响起来。
            guard let self, self.isPlaying else { return }
            self.player.play()
            self.startBackgroundReaderIfNeeded()
        }
    }

    func play() {
        player.play()
        isPlaying = true
        backgroundReader?.resume()
        startBackgroundReaderIfNeeded()
    }

    func pause() {
        player.pause()
        isPlaying = false
        backgroundReader?.pause()
    }

    func toggle() {
        isPlaying ? pause() : play()
    }

    func seek(by seconds: Double) {
        let proposed = currentTime + seconds
        let upper = duration > 0 ? max(0, duration - 0.2) : proposed
        let target = max(0, min(proposed, upper))
        if let backgroundReader, backgroundReader.isRunning {
            backgroundReader.seek(to: target)
        }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        if let progressObserver {
            player.removeTimeObserver(progressObserver)
        }
        progressObserver = nil
        player.pause()
        isPlaying = false
        isActuallyPlaying = false
        backgroundReader?.stop()
        backgroundReader = nil
        // 切集 / 退出时清掉旧画面，否则新片源首帧到达前会闪一下上一集。
        lastFrame = nil
        item?.remove(output)
        player.replaceCurrentItem(with: nil)
        item = nil
        currentURL = nil
    }

    // MARK: - 后台取帧

    /// App 进/出后台。后台期间 `AVPlayerItemVideoOutput` 不出帧，换成自解码。
    func setAppBackground(_ flag: Bool) {
        guard flag != isInBackground else { return }
        isInBackground = flag
        if flag {
            startBackgroundReaderIfNeeded()
        } else if let reader = backgroundReader {
            // 后台期间自解码是主时钟。回前台时如果 AVPlayer 位置跟它差得多，先对齐再切回，
            // 免得画面突然跳一下。
            let readerTime = reader.currentTime
            let playerTime = player.currentTime().seconds
            if playerTime.isFinite, abs(playerTime - readerTime) > 1.0 {
                player.seek(to: CMTime(seconds: readerTime, preferredTimescale: 600),
                            toleranceBefore: .zero, toleranceAfter: .zero)
            }
            reader.stop()
            backgroundReader = nil
        }
    }

    private func startBackgroundReaderIfNeeded() {
        guard isInBackground, isPlaying, backgroundReader == nil, let url = currentURL else { return }
        let start = player.currentTime().seconds
        backgroundDelivered = false
        let reader = HongguoFrameReader()
        reader.onLog = { [weak self] message in self?.onLog?(message) }
        reader.onEnded = { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.isPlaying = false
                self.onEnded?()
            }
        }
        if reader.start(url: url, at: start.isFinite ? max(0, start) : 0) {
            backgroundReader = reader
            onLog?("红果后台取帧：已接管（从 \(Int(max(0, start))) 秒起自解码）")
        } else {
            onLog?("红果后台取帧：启动失败，锁屏期间画面将停在最后一帧")
        }
    }

    /// 当前显示时刻的帧。
    ///
    /// 渲染 tick 是固定 30fps，而视频帧率可能是 24/25/30fps 且有缓冲空档，
    /// `hasNewPixelBuffer` 为 false 是常态。以前这种情况返回 nil，渲染器就画
    /// 「等待画面」把正常画面盖掉，看起来就是一闪一闪。现在没有新帧时回退到
    /// 最后一帧，画面只会定格、不会闪回提示页。
    func copyFrame() -> CVPixelBuffer? {
        // 后台：AVPlayerItemVideoOutput 已经不出帧了，用自解码的那一份。
        if let backgroundReader, backgroundReader.isRunning {
            if let buffer = backgroundReader.copyFrame() {
                if !backgroundDelivered {
                    backgroundDelivered = true
                    onLog?("红果后台取帧：已出第一帧（自解码接管成功）")
                }
                lastFrame = buffer
                hasDeliveredFrames = true
                return buffer
            }
            return lastFrame
        }
        guard item != nil else { return nil }
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        if output.hasNewPixelBuffer(forItemTime: time),
           let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
            lastFrame = buffer
            hasDeliveredFrames = true
            return buffer
        }
        return lastFrame
    }
}

/// 后台自解码取帧器。
///
/// iOS 后台/锁屏时 `AVPlayerItemVideoOutput` 会停帧（解码需求跟着屏幕刷新走），
/// 但 `AVAssetReader` 是我们自己拉帧，不依赖任何可见画面，只要进程还活着就能继续解。
/// 这里按样本 PTS 对墙钟节流，保证后台和前台播放速度一致。
final class HongguoFrameReader {
    private let queue = DispatchQueue(label: "local.zynpj.hongguo.frame-reader", qos: .userInitiated)
    private let lock = NSLock()

    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var latest: CVPixelBuffer?
    private var sourceURL: URL?
    private var running = false
    private var paused = false
    private var mediaTime: Double = 0
    private var generation = 0

    var onLog: ((String) -> Void)?
    var onEnded: (() -> Void)?

    var isRunning: Bool { lock.withLock { running } }
    var currentTime: Double { lock.withLock { mediaTime } }

    func start(url: URL, at seconds: Double) -> Bool {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = asset.tracks(withMediaType: .video).first else {
            report("红果后台取帧：视频轨读取失败")
            return false
        }
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            report("红果后台取帧：AVAssetReader 创建失败（\(error.localizedDescription)）")
            return false
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            report("红果后台取帧：无法添加视频输出")
            return false
        }
        reader.add(output)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: max(0, seconds), preferredTimescale: 600),
            duration: .positiveInfinity
        )
        guard reader.startReading() else {
            report("红果后台取帧：startReading 失败（\(reader.error?.localizedDescription ?? "未知")）")
            return false
        }

        var token = 0
        lock.withLock {
            generation += 1
            token = generation
            self.reader = reader
            self.output = output
            self.sourceURL = url
            running = true
            paused = false
            mediaTime = max(0, seconds)
            latest = nil
        }
        queue.async { [weak self] in self?.loop(token: token) }
        return true
    }

    func pause() { lock.withLock { paused = true } }

    func resume() {
        var resumeAt: Double = 0
        let doResume = lock.withLock { () -> Bool in
            guard paused else { return false }
            paused = false
            resumeAt = mediaTime
            return true
        }
        guard doResume else { return }
        // 暂停再继续：把自解码从当前位置重新拉起，最省事也最稳。
        restart(at: resumeAt)
    }

    func seek(to seconds: Double) {
        restart(at: max(0, seconds))
    }

    func copyFrame() -> CVPixelBuffer? {
        lock.withLock { latest }
    }

    func stop() {
        let reader: AVAssetReader? = lock.withLock {
            running = false
            generation += 1
            let r = self.reader
            self.reader = nil
            self.output = nil
            latest = nil
            return r
        }
        reader?.cancelReading()
    }

    private func restart(at seconds: Double) {
        let url = lock.withLock { sourceURL }
        guard let url else { return }
        stop()
        _ = start(url: url, at: seconds)
    }

    /// 日志一律回主线程：宿主那侧的日志缓冲不是线程安全的。
    private func report(_ message: String) {
        let callback = onLog
        DispatchQueue.main.async { callback?(message) }
    }

    private func loop(token: Int) {
        var anchorHost = CACurrentMediaTime()
        var anchorPTS: Double?

        while true {
            let state = lock.withLock { (generation, paused) }
            guard state.0 == token else { break }
            if state.1 {
                Thread.sleep(forTimeInterval: 0.05)
                continue
            }
            guard let output = lock.withLock({ self.output }),
                  let sample = output.copyNextSampleBuffer() else {
                // 播完 / 失败
                let status = lock.withLock { (self.generation, self.reader?.status) }
                guard status.0 == token else { break }
                if status.1 == .completed {
                    lock.withLock { running = false }
                    let ended = onEnded
                    DispatchQueue.main.async { ended?() }
                } else if status.1 == .failed {
                    let message = lock.withLock { self.reader?.error?.localizedDescription } ?? "未知错误"
                    lock.withLock { running = false }
                    report("红果后台取帧：解码中断（\(message)）")
                }
                break
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if pts.isFinite {
                if anchorPTS == nil { anchorPTS = pts }
                if let base = anchorPTS {
                    let target = anchorHost + (pts - base)
                    let now = CACurrentMediaTime()
                    if target > now { Thread.sleep(forTimeInterval: target - now) }
                }
            }
            if let buffer = CMSampleBufferGetImageBuffer(sample) {
                let current = lock.withLock { self.generation }
                guard current == token else { break }
                lock.withLock {
                    latest = buffer
                    if pts.isFinite { mediaTime = pts }
                }
            }
        }
    }
}
