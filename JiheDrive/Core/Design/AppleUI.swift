import SwiftUI

// MARK: - 卡片

/// 分组卡片：secondarySystemGroupedBackground + 12 圆角 + 极淡扩散阴影
struct AppleCard<Content: View>: View {
    private let padding: EdgeInsets
    private let tint: Color?
    private let onTap: (() -> Void)?
    private let content: Content

    init(
        padding: CGFloat = 16,
        tint: Color? = nil,
        onTap: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = EdgeInsets(top: padding, leading: padding, bottom: padding, trailing: padding)
        self.tint = tint
        self.onTap = onTap
        self.content = content()
    }

    init(
        padding: EdgeInsets,
        tint: Color? = nil,
        onTap: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.tint = tint
        self.onTap = onTap
        self.content = content()
    }

    var body: some View {
        Group {
            if let onTap {
                Button(action: onTap) { inner }
                    .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
            } else {
                inner
            }
        }
    }

    private var inner: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(tint ?? Theme.surface)
            )
            .shadow(color: Theme.cardShadow, radius: 24, x: 0, y: 4)
    }
}

// MARK: - 标题

struct LargeTitle<Trailing: View>: View {
    private let text: String
    private let subtitle: String?
    private let trailing: Trailing

    init(_ text: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.text = text
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                    .font(Theme.largeTitle)
                    .foregroundStyle(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}

extension LargeTitle where Trailing == EmptyView {
    init(_ text: String, subtitle: String? = nil) {
        self.init(text, subtitle: subtitle) { EmptyView() }
    }
}

/// 分组标题：13pt 次要色，左缩进与卡片内文字对齐
struct SectionHeader: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 4)
            .padding(.top, 24)
            .padding(.bottom, 8)
    }
}

// MARK: - 小件

struct HairLine: View {
    var inset: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(Theme.separator)
            .frame(height: 0.5)
            .padding(.leading, inset)
    }
}

struct SkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12
    var radius: CGFloat = 8

    @State private var dim = false

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Theme.surfaceAlt)
            .opacity(dim ? 0.42 : 1)
            .frame(width: width, height: height)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                    dim = true
                }
            }
    }
}

struct RideListSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBar(width: 72, height: 12)
                SkeletonBar(width: 128, height: 28, radius: 8)
                HStack(spacing: 12) {
                    SkeletonBar(height: 36, radius: 10)
                    SkeletonBar(height: 36, radius: 10)
                    SkeletonBar(height: 36, radius: 10)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.surface)
            )

            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBar(width: 88, height: 14)
                    VStack(spacing: 0) {
                        ForEach(0..<2, id: \.self) { row in
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 8) {
                                    SkeletonBar(width: 72, height: 12)
                                    SkeletonBar(width: 72, height: 72, radius: 12)
                                }
                                VStack(alignment: .leading, spacing: 8) {
                                    SkeletonBar(width: 96, height: 18)
                                    SkeletonBar(height: 12)
                                    SkeletonBar(width: 140, height: 10)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            if row == 0 { HairLine(inset: 12) }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Theme.surface)
                    )
                }
            }
        }
        .padding(.top, 8)
    }
}

struct IconBadge: View {
    let icon: String
    var color: Color = Theme.brand
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: min(12, size * 0.28), style: .continuous)
                .fill(Theme.surfaceAlt)
            Image(systemName: icon)
                .font(.system(size: size * 0.44, weight: .medium))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var pulsing: Bool = false

    @State private var breathe = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .scaleEffect(pulsing && breathe ? 1.35 : 1)
                .animation(pulsing ? Motion.breathe : nil, value: breathe)

            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.12))
        )
        .onAppear { if pulsing { breathe = true } }
    }
}

struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.82))
            )
            .padding(.horizontal, 28)
            .shadow(color: Color.black.opacity(0.2), radius: 12, y: 4)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - 按钮

struct PrimaryButton: View {
    let label: String
    var icon: String?
    var color: Color = Theme.brand
    var filled: Bool = true
    var enabled: Bool = true
    var loading: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if loading {
                    ProgressView()
                        .scaleEffect(0.8)
                        .tint(filled ? .white : color)
                } else {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 16, weight: .semibold))
                    }
                    Text(label)
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .foregroundStyle(filled ? Color.white : color)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
                    .fill(filled ? color : Theme.surfaceAlt)
            )
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(PressableStyle(scale: 0.985, brightness: 0))
        .disabled(!enabled || loading)
    }
}

/// 头部圆形按钮：44×44 触控区 + 半透明材质
struct HeaderAction: View {
    let icon: String
    var label: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.label)
                .frame(width: Theme.tap, height: Theme.tap)
                .background(
                    Circle().fill(.ultraThinMaterial)
                )
        }
        .buttonStyle(PressableStyle(scale: 0.92, brightness: 0))
        .accessibilityLabel(label ?? icon)
    }
}

// MARK: - 提示

struct SoftBanner: View {
    let text: String
    var icon: String = "exclamationmark.triangle.fill"
    var tone: Color = Theme.orange

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tone)
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(Theme.label)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(tone.opacity(0.10))
        )
    }
}

// MARK: - 数据小件

/// 指标块：弱填充底 + 次要色标题 + 主标签数值，颜色只用于图标
struct MetricChip: View {
    let title: String
    let value: String
    var unit: String?
    var icon: String?
    var color: Color = Theme.secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                }
                Text(title)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
                .fill(Theme.surfaceAlt)
        )
    }
}

/// 主视觉上的玻璃标签
struct GlassTag: View {
    let text: String
    var icon: String?
    var tint: Color = Theme.label

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous).fill(.ultraThinMaterial)
        )
    }
}

/// 环形进度。充电中外圈会呼吸发光。
struct RingProgress: View {
    let progress: Double
    var color: Color = Theme.brand
    var track: Color = Color(uiColor: .tertiarySystemFill)
    var lineWidth: CGFloat = 8
    var size: CGFloat = 54
    var charging: Bool = false

    @State private var shown: Double = 0
    @State private var glow = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(track, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

            Circle()
                .trim(from: 0, to: max(0.001, min(1, shown)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: charging ? color.opacity(glow ? 0.75 : 0.22) : .clear, radius: charging ? 8 : 0)
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(Motion.gauge) { shown = max(0, min(1, progress)) }
            if charging {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    glow = true
                }
            }
        }
        .onChange(of: progress) { value in
            withAnimation(Motion.gauge) { shown = max(0, min(1, value)) }
        }
        .onChange(of: charging) { value in
            if value {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    glow = true
                }
            } else {
                glow = false
            }
        }
    }
}

/// 电量条：对齐小程序 en-bar。充电时绿色扫光 + 闪电图标脉冲。
struct ChargingBar: View {
    var progress: CGFloat
    var charging: Bool
    var width: CGFloat = 140
    var height: CGFloat = 6
    var track: Color
    var fill: Color

    @State private var shine: CGFloat = 0
    @State private var boltPulse = false

    private var fillWidth: CGFloat {
        max(5, width * min(1, max(0, progress)))
    }

    var body: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(track)
                    .frame(width: width, height: height)

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [fill.opacity(0.68), fill],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: fillWidth, height: height)
                    .overlay(alignment: .leading) {
                        if charging {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [.clear, Color.white.opacity(0.65), .clear],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: 36, height: height)
                                .offset(x: shine)
                        }
                    }
                    .clipShape(Capsule())
            }
            .frame(width: width, height: height)
            .clipShape(Capsule())

            if charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.green)
                    .scaleEffect(boltPulse ? 1.18 : 0.88)
                    .opacity(boltPulse ? 1 : 0.55)
                    .shadow(color: Theme.green.opacity(boltPulse ? 0.7 : 0.2), radius: 4)
            }
        }
        .onAppear { startMotion() }
        .onChange(of: charging) { value in
            if value { startMotion() } else {
                shine = 0
                boltPulse = false
            }
        }
    }

    private func startMotion() {
        guard charging else { return }
        shine = -24
        withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) {
            shine = width
        }
        withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
            boltPulse = true
        }
    }
}

/// 卡片内的标题行
struct CardTitle: View {
    let text: String
    var icon: String?
    var tint: Color = Theme.brand
    var trailing: String?

    var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(text)
                .font(Theme.headline)
                .foregroundStyle(Theme.label)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(Theme.footnote)
                    .foregroundStyle(Theme.secondary)
            }
        }
    }
}

// MARK: - 表单行 / 弹层

struct InfoRow: View {
    let title: String
    let value: String
    var valueColor: Color = Theme.label
    var mono: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(Theme.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 15, weight: .medium, design: mono ? .monospaced : .default))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SheetHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    let onClose: () -> Void
    var trailing: Trailing

    init(
        title: String,
        subtitle: String? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onClose = onClose
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 10) {
            Capsule()
                .fill(Theme.opaqueSeparator.opacity(0.55))
                .frame(width: 36, height: 5)
                .padding(.top, 6)

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)

                HStack(spacing: 8) { trailing }

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.surfaceAlt))
                }
                .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, Theme.page)
            .padding(.bottom, 8)
        }
        // 磨砂底：内容从头部下方滚过时是一层玻璃，而不是硬切
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.separator.opacity(0.7))
                .frame(height: 0.5)
        }
    }
}

struct SheetShell<Content: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    let onClose: () -> Void
    let trailing: Trailing
    let content: Content

    /// 旧签名：无头部右侧操作区
    init(
        title: String,
        subtitle: String? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) where Trailing == EmptyView {
        self.init(
            title: title,
            subtitle: subtitle,
            onClose: onClose,
            trailing: { EmptyView() },
            content: content
        )
    }

    /// 带 trailing 的完整签名（必须显式写 trailing: 标签，避免尾随闭包误绑）
    init(
        title: String,
        subtitle: String? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onClose = onClose
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        // safeAreaInset 而不是 VStack：头部固定在顶部，滚动内容从它下面穿过去
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.groupedBackground.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 4) {
                SheetHeader(title: title, subtitle: subtitle, onClose: onClose, trailing: { trailing })
            }
    }
}

extension View {
    /// 统一弹窗外观：自带把手（所以隐藏系统把手）+ 大圆角 + 与页面同色的底
    func sheetChrome(detents: Set<PresentationDetent> = [.large]) -> some View {
        self
            .presentationDetents(detents)
            .presentationDragIndicator(.hidden)
            .modifier(IOS16SheetChrome())
    }
}

/// `presentationCornerRadius` 与 `presentationBackground` 是 iOS 16.4 才有的；
/// 16.0–16.3 用系统默认圆角/背景，保证弹窗功能正常。
private struct IOS16SheetChrome: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content
                .presentationCornerRadius(28)
                .presentationBackground(Theme.groupedBackground)
        } else {
            content
        }
    }
}
