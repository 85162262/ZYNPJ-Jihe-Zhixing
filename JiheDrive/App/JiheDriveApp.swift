import SwiftUI
import UserNotifications

@main
struct JiheDriveApp: App {
    init() {
        // 2.1.19：老版本默认值是 30 秒，升级后一次性迁到 5 秒离车保护；
        // 用户明确选过其它档位的不覆盖。
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "didAdoptFastDisconnect219") {
            let saved = defaults.object(forKey: "wifiDisconnectAutoStopSeconds") as? Int
            if saved == nil || saved == 30 {
                defaults.set(ReceiverConfiguration.DisconnectAutoStop.sec5.rawValue,
                             forKey: "wifiDisconnectAutoStopSeconds")
            }
            defaults.set(true, forKey: "didAdoptFastDisconnect219")
        }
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
