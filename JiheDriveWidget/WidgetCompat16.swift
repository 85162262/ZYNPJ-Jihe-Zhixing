import SwiftUI
import WidgetKit

// MARK: - Widget iOS 16 兼容层
// `.containerBackground(for: .widget)` 是 iOS 17 新增 API，
// iOS 16 上用普通背景兜底，保证 16.7 能编译、17+ 行为不变。

extension View {
    @ViewBuilder
    func widgetContainerBackgroundCompat<V: View>(@ViewBuilder content: () -> V) -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(for: .widget, content: content)
        } else {
            self.background(content())
        }
    }
}
