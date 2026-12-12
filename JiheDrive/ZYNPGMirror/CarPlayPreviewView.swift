//
//  CarPlayPreviewView.swift
//  JiheDrive
//
//  2.1.38：手机端 CarPlay 画面。解码结果来自 ZeehoOutput 的主屏 DecoderSlot，
//  这里只负责把 CVPixelBuffer 塞进 AVSampleBufferDisplayLayer，并把点按映射成
//  CarPlay 触摸屏的显示像素坐标，交给上层用 hidSendReport 回传。
//

import AVFoundation
import UIKit

final class CarPlayPreviewView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    private var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

    /// 画面内容的像素尺寸（CarPlay 主屏 1024×600；应用市场 1024×600）。
    private(set) var displaySize = CGSize(width: CGFloat(ZeehoOutput.width), height: CGFloat(ZeehoOutput.height))

    /// (x, y, down) —— 坐标为 0…宽-1 / 0…高-1 的显示像素。
    var onTouch: ((Int, Int, Bool) -> Void)?
    /// 画面长时间没新帧时用来显示提示文案。
    var placeholderText: String? {
        didSet { placeholderLabel.text = placeholderText; placeholderLabel.isHidden = placeholderText == nil }
    }

    private let placeholderLabel = UILabel()
    private var lastEnqueueTime: CFTimeInterval = 0
    private var isTouching = false
    private var lastTouchPoint: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        backgroundColor = .black
        isOpaque = true
        isMultipleTouchEnabled = false
        clipsToBounds = true
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        displayLayer.isOpaque = true

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.textColor = UIColor.white.withAlphaComponent(0.6)
        placeholderLabel.font = .systemFont(ofSize: 13, weight: .medium)
        placeholderLabel.textAlignment = .center
        placeholderLabel.numberOfLines = 0
        placeholderLabel.isUserInteractionEnabled = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            placeholderLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            placeholderLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12)
        ])
    }

    // MARK: - 画面

    func enqueue(_ pixelBuffer: CVPixelBuffer) {
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        if width > 1, height > 1, displaySize.width != width || displaySize.height != height {
            displaySize = CGSize(width: width, height: height)
        }
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                          imageBuffer: pixelBuffer,
                                                          formatDescriptionOut: &format) == noErr,
              let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                                                       imageBuffer: pixelBuffer,
                                                       formatDescription: format,
                                                       sampleTiming: &timing,
                                                       sampleBufferOut: &sample) == noErr,
              let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let raw = CFArrayGetValueAtIndex(attachments, 0)
            let dict = unsafeBitCast(raw, to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        if displayLayer.status == .failed {
            displayLayer.flush()
        }
        displayLayer.enqueue(sample)
        lastEnqueueTime = CACurrentMediaTime()
    }

    func reset() {
        displayLayer.flushAndRemoveImage()
    }

    // MARK: - 触摸 → 显示像素

    /// 画面在视图里的实际矩形（等比缩放）。只有落在这块区域里的点才算有效触摸。
    private var videoRect: CGRect {
        let size = displaySize
        guard size.width > 1, size.height > 1, bounds.width > 1, bounds.height > 1 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
    }

    private func imagePoint(for point: CGPoint) -> CGPoint? {
        let rect = videoRect
        guard rect.width > 1, rect.height > 1 else { return nil }
        let nx = (point.x - rect.minX) / rect.width
        let ny = (point.y - rect.minY) / rect.height
        guard nx >= 0, nx <= 1, ny >= 0, ny <= 1 else { return nil }
        return CGPoint(x: nx * (displaySize.width - 1), y: ny * (displaySize.height - 1))
    }

    private func emit(_ touch: UITouch?, down: Bool) {
        guard let touch else {
            if let last = lastTouchPoint { send(last, down: down) }
            lastTouchPoint = nil
            isTouching = false
            return
        }
        let location = touch.location(in: self)
        guard let mapped = imagePoint(for: location) else {
            // 手指移出画面：先把上一次的位置抬手，避免 CarPlay 那边一直按着。
            if isTouching, let last = lastTouchPoint, !down {
                send(last, down: false)
                lastTouchPoint = nil
                isTouching = false
            }
            return
        }
        lastTouchPoint = mapped
        isTouching = down
        send(mapped, down: down)
    }

    private func send(_ point: CGPoint, down: Bool) {
        onTouch?(Int(point.x.rounded()), Int(point.y.rounded()), down)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        isTouching = true
        emit(touch, down: true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        emit(touch, down: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        emit(touch, down: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        releaseTouch()
    }

    /// 预览被隐藏 / 全屏切换时，把可能还按着的点抬手。
    func releaseTouch() {
        if isTouching, let last = lastTouchPoint {
            send(last, down: false)
        }
        isTouching = false
        lastTouchPoint = nil
    }
}

/// 把 `NativeReceiver.previewFrame()` 按固定频率灌进 `CarPlayPreviewView`。
/// 卡片和全屏各用一个实例，同一时刻只有一个是可见的。
final class CarPlayPreviewPump {
    private weak var view: CarPlayPreviewView?
    private weak var receiver: NativeReceiver?
    private let fps: Int
    private var link: CADisplayLink?
    private var proxy: LinkProxy?
    private var lastTick: CFTimeInterval = 0
    private var lastPointer: UnsafeMutableRawPointer?
    /// 连续多久没有新帧就把提示文案交给上层。
    var onStallChanged: ((Bool) -> Void)?
    private var stalled = false

    init(view: CarPlayPreviewView, receiver: NativeReceiver, fps: Int = 30) {
        self.view = view
        self.receiver = receiver
        self.fps = max(5, min(60, fps))
    }

    func start() {
        guard link == nil else { return }
        let proxy = LinkProxy(pump: self)
        let link = CADisplayLink(target: proxy, selector: #selector(LinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(fps), maximum: Float(fps), preferred: Float(fps))
        link.add(to: .main, forMode: .common)
        self.proxy = proxy
        self.link = link
        lastTick = 0
    }

    func stop() {
        link?.invalidate()
        link = nil
        proxy = nil
        lastPointer = nil
        lastTick = 0
        if stalled {
            stalled = false
            onStallChanged?(false)
        }
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        guard now - lastTick >= 1.0 / Double(fps) else { return }
        lastTick = now
        guard let view, let receiver, let frame = receiver.previewFrame() else {
            if !stalled { stalled = true; onStallChanged?(true) }
            return
        }
        if stalled { stalled = false; onStallChanged?(false) }
        let pointer = CVPixelBufferGetBaseAddress(frame)
        if let pointer, pointer == lastPointer { return }
        lastPointer = pointer
        view.enqueue(frame)
    }

    private final class LinkProxy: NSObject {
        weak var pump: CarPlayPreviewPump?
        init(pump: CarPlayPreviewPump) { self.pump = pump }
        @objc func tick(_ link: CADisplayLink) { pump?.tick(link) }
    }
}

