import Foundation
import UserNotifications

/// 信达ERP 每日本地提醒。
/// 由 iOS 系统按日历触发器弹出通知栏横幅，App 不需要后台权限、不需要联网、不需要推送证书，
/// 全能签 / 自签 IPA 也能正常使用；唯一前提是用户首次点「允许通知」。
enum ReminderManager {

    static let enabledKey = "xinda_erp_reminder_enabled"
    static let hourKey = "xinda_erp_reminder_hour"
    static let minuteKey = "xinda_erp_reminder_minute"
    static let pageKey = "xinda_erp_reminder_page"

    static let requestID = "xinda_erp_daily_reminder"
    static let defaultPage = "report"
    static let openPageNotification = Notification.Name("XindaERP_OpenPage")

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    /// 注册默认值，之后读 integer(forKey:) 就一定是合法时间
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            enabledKey: false,
            hourKey: 7,
            minuteKey: 0,
            pageKey: defaultPage,
        ])
    }

    static func requestAuthorization(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    /// 按当前设置重新注册（或取消）每日重复通知
    static func apply() {
        let d = UserDefaults.standard
        guard d.bool(forKey: enabledKey) else {
            cancel()
            return
        }
        schedule(
            hour: d.integer(forKey: hourKey),
            minute: d.integer(forKey: minuteKey),
            page: d.string(forKey: pageKey) ?? defaultPage
        )
    }

    private static func schedule(hour: Int, minute: Int, page: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [requestID])

        let content = UNMutableNotificationContent()
        content.title = "信达ERP"
        content.body = bodyForPage(page)
        content.sound = .default
        content.userInfo = ["page": page]

        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: requestID, content: content, trigger: trigger)
        center.add(request) { error in
            if let error = error {
                print("ReminderManager schedule failed: \(error)")
            }
        }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [requestID])
    }

    private static func bodyForPage(_ page: String) -> String {
        switch page {
        case "report": return "该看今天的报表了"
        case "receive": return "该处理今天的入库了"
        case "inventory": return "该核对一下库存了"
        case "dashboard": return "记得打开信达ERP看看今天的数据"
        default: return "记得打开信达ERP看看今天的数据"
        }
    }
}
