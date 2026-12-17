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
            if granted {
                // 授权通过后再注册远程通知；描述文件缺 aps-environment 时会走失败回调，不影响 App 使用
                DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
                ReminderManager.apply()   // 本地每日提醒（APNs 未配好时的到点兜底）
            }
        }

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UINavigationController(rootViewController: MainViewController())
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    // MARK: - APNs 注册回调

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        APNsClient.reportToken(deviceToken)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // 常见于全能签用了不含 aps-environment 的描述文件：只记日志，不弹窗打扰
        print("APNs register failed (push profile missing?): \(error.localizedDescription)")
    }

    // MARK: - URL Scheme 入口（BOT 消息里的 xindaerp://sync?d=... ）

    func application(_ app: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        if let result = APNsClient.parseScheme(url) {
            SyncDetailViewController.present(result: result)
            return true
        }
        return false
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

    /// 点击通知：
    ///  · APNs 补录结果通知带 sync_json → 打开 App 内原生详情页
    ///  · 本地每日提醒带 page → 交主界面跳到对应 ERP 页面
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        if let json = info["sync_json"] as? String, let result = SyncResult.parse(json) {
            SyncDetailViewController.present(result: result)
        } else if let dict = info["sync"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let result = try? JSONDecoder().decode(SyncResult.self, from: data) {
            SyncDetailViewController.present(result: result)
        } else {
            let page = info["page"] as? String ?? ReminderManager.defaultPage
            NotificationCenter.default.post(
                name: ReminderManager.openPageNotification,
                object: nil,
                userInfo: ["page": page]
            )
        }
        completionHandler()
    }
}
