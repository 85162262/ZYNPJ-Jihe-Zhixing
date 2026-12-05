import SwiftUI
import UIKit

// MARK: - iOS 16 兼容层
// 部署目标从 iOS 17 降到 16.7 后，原先直接使用的 iOS 17 专属 API
// 全部收敛到这里，业务代码只调用兼容方法。

enum Haptics {
    private static let generator = UISelectionFeedbackGenerator()

    /// 等价于 iOS 17 的 `.sensoryFeedback(.selection, trigger:)`
    static func selection() {
        generator.selectionChanged()
        generator.prepare()
    }
}

extension View {
    /// 等价于 iOS 17 的 `.contentTransition(.symbolEffect(.replace))`
    @ViewBuilder
    func symbolReplaceTransition() -> some View {
        if #available(iOS 17.0, *) {
            contentTransition(.symbolEffect(.replace))
        } else {
            contentTransition(.opacity)
        }
    }
}
