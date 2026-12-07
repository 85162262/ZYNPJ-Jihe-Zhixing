import SwiftUI

/// 「用户属性」卡（对齐新版客户端的 ProfileUserCard）：
/// 智能服务胶囊 + 到期剩余天数 / 头像 + SVIP 昵称 + 签名 + 任务入口 / 六格数据 / 右下皇冠水印。
struct ProfileUserCardView: View {
    let profile: UserProfileStore.Profile?
    /// 连续签到天数；nil 表示还没拉到签到状态
    let signinDays: Int?
    /// 任务入口（签到 / 盲盒 / 社区任务都在这个弹层里）
    let onTasks: () -> Void
    /// 签到格
    let onSignin: () -> Void

    private var gold: Color { Color(hex: 0xE2C079) }
    private var goldDeep: Color { Color(hex: 0xC9A458) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 14) {
                serviceRow
                identityRow
                statsGrid
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "crown")
                .font(.system(size: 104, weight: .ultraLight))
                .foregroundStyle(gold.opacity(0.10))
                .rotationEffect(.degrees(-10))
                .offset(x: 26, y: 34)
                .allowsHitTesting(false)
        }
        .background(CardBackground())
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Theme.cardShadow, radius: 24, x: 0, y: 4)
    }

    // MARK: - 智能服务

    private var serviceRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .bold))
                Text("智能服务")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(Color(hex: 0x2B1F06))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(
                    LinearGradient(
                        colors: [Color(hex: 0xF6E1A4), gold, goldDeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            )

            Spacer(minLength: 8)

            Text(serviceText)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(serviceAvailable ? gold.opacity(0.92) : Theme.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var serviceAvailable: Bool {
        profile?.serviceEndDate?.isEmpty == false
    }

    private var serviceText: String {
        guard let profile, let end = profile.serviceEndDate, !end.isEmpty else {
            return "智能服务未开通"
        }
        if let days = profile.serviceDaysLeft {
            return "剩 \(days) 天 · \(end)"
        }
        return end
    }

    // MARK: - 身份

    private var identityRow: some View {
        HStack(spacing: 12) {
            avatar

            VStack(alignment: .leading, spacing: 4) {
                Text("SVIP: \(nickname)")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if let signature, !signature.isEmpty {
                    Text(signature)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

            Button(action: onTasks) {
                Text("任务")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .background(Capsule().fill(Theme.surfaceAlt.opacity(0.7)))
                    .overlay(Capsule().strokeBorder(Theme.label.opacity(0.16), lineWidth: 0.8))
            }
            .buttonStyle(PressableStyle(scale: 0.96, brightness: 0))
            .accessibilityLabel("任务")
        }
    }

    private var nickname: String {
        guard let name = profile?.nickName, !name.isEmpty else { return "极核骑手" }
        return name
    }

    private var signature: String? {
        profile?.signature
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(Theme.brand.opacity(0.12))
            if let url = profile?.avatarURL {
                CachedRemoteImage(url: url, contentMode: .fill)
                    .clipShape(Circle())
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Theme.brand)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(Circle())
    }

    // MARK: - 六格

    private var statsGrid: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                statCell(title: "积分", value: pointsText, unit: nil, action: nil)
                statCell(title: "签到", value: signinDays.map { "\($0)" } ?? "—", unit: "天", action: onSignin)
                statCell(title: "碳贡献", value: greenText, unit: "kg", action: nil)
            }
            HStack(spacing: 12) {
                statCell(title: "发帖", value: profile.map { "\($0.postsNum)" } ?? "—", unit: nil, action: nil)
                statCell(title: "关注", value: profile?.followNum.map { "\($0)" } ?? "—", unit: nil, action: nil)
                statCell(title: "粉丝", value: profile.map { "\($0.fansNum)" } ?? "—", unit: nil, action: nil)
            }
        }
    }

    private var pointsText: String {
        guard let profile else { return "—" }
        return "\(profile.score)"
    }

    private var greenText: String {
        guard let green = profile?.green else { return "—" }
        let rounded = (green * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.001 {
            return "\(Int(rounded))"
        }
        return String(format: "%.1f", rounded)
    }

    private func statCell(title: String, value: String, unit: String?, action: (() -> Void)?) -> some View {
        let content = VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.label)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())

        return Group {
            if let action {
                Button(action: action) { content }
                    .buttonStyle(PressableStyle(scale: 0.97, brightness: 0))
            } else {
                content
            }
        }
    }
}

// MARK: - 卡片底

private struct CardBackground: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Theme.surface,
                            Theme.surface.mixed(with: Color(hex: 0xE2C079), amount: 0.045)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.label.opacity(0.05), lineWidth: 0.8)
        }
    }
}
