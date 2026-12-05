import SwiftUI
import UIKit

/// 第二页：内嵌 CarWithin 接收端（CarPlay → 极核仪表）。
/// 只有真正切到这一页时才创建 UIKit 控制器，避免 App 启动阶段就把整个接收端界面建出来。
struct CarWithinTabView: View {
    @Environment(\.activeMainTab) private var activeTab
    let bmsRequestToken: Int
    @State private var loaded = false

    var body: some View {
        ZStack {
            if loaded {
                CarWithinPage(bmsRequestToken: bmsRequestToken)
            } else {
                Color.clear
            }
        }
        .onAppear {
            if activeTab == .mirror { loaded = true }
        }
        .onChange(of: activeTab) { tab in
            if tab == .mirror { loaded = true }
        }
    }
}

private struct CarWithinPage: UIViewControllerRepresentable {
    let bmsRequestToken: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        let receiver = ReceiverViewController()
        let navigation = UINavigationController(rootViewController: receiver)

        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        navigation.navigationBar.standardAppearance = appearance
        navigation.navigationBar.scrollEdgeAppearance = appearance
        navigation.navigationBar.tintColor = .systemBlue
        navigation.navigationBar.prefersLargeTitles = false
        context.coordinator.receiver = receiver
        context.coordinator.handle(token: bmsRequestToken)
        return navigation
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        context.coordinator.handle(token: bmsRequestToken)
    }

    final class Coordinator {
        weak var receiver: ReceiverViewController?
        private var lastToken = 0

        func handle(token: Int) {
            guard token > 0, token != lastToken else { return }
            lastToken = token
            DispatchQueue.main.async { [weak self] in
                self?.receiver?.requestBMSSettings()
            }
        }
    }
}
