import UIKit
import UserNotifications

@main
class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        ReminderManager.registerDefaults()

        // 必须先设置 delegate，点击通知冷启动时才会回调 didReceive response
        UNUserNotificationCenter.current().delegate = self
        ReminderManager.requestAuthorization { granted in
            // 用户已授权且设置里开着提醒时，重新登记一次（系统在重装/重启后仍会保留，
            // 这里重复注册同一 identifier 会覆盖，不会弹出多条）
            if granted { ReminderManager.apply() }
        }

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UINavigationController(rootViewController: MainViewController())
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// App 在前台时也显示横幅（默认前台不弹）
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    /// 点击通知：把目标页面交给主界面去加载；若 WebView 还没建好，主界面会暂存后处理
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let page = response.notification.request.content.userInfo["page"] as? String
            ?? ReminderManager.defaultPage
        NotificationCenter.default.post(
            name: ReminderManager.openPageNotification,
            object: nil,
            userInfo: ["page": page]
        )
        completionHandler()
    }
}
