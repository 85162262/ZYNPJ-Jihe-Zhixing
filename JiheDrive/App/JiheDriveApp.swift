import SwiftUI
import UserNotifications

@main
struct JiheDriveApp: App {
    init() {
        ResourceCache.bootstrap()
        UNUserNotificationCenter.current().delegate = NotificationGate.shared
        // 之前开启过 BMS 的用户，冷启动直接开始连接保护板；不再依赖进入电池页手动点。
        BMSBootstrapper.startIfConfigured()
        // 车机蓝牙自动唤醒必须在冷启动就武装：挂经典蓝牙路由监听、BLE 待连接、OBD 复用触发。
        // 之前这里漏了调用，整条自动唤醒链路只有设置页的“手动测试”按钮能走通。
        AppAutoStartCoordinator.shared.bootstrapOnLaunch()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

/// 前台也弹出横幅，否则人在 App 里时新消息没提示
final class NotificationGate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationGate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .badge, .list]
    }
}
