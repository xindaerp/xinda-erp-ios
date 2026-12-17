import Foundation

/// 设备令牌上报 + URL Scheme 入口解析。
/// 服务端 apns_push.notify() 负责真正发推送；这里只负责把本机 token 交给 ECS 登记，
/// 以及在 APNs 未配置好时，用 BOT 消息里的 xindaerp:// 链接打开同一个原生详情页。
enum APNsClient {

    private static let activeSlotKey = "xinda_erp_active_slot"
    private static let customURLKey = "xinda_erp_url_custom"
    private static let slots: [(String, String)] = [
        ("xinda_erp_url_ecs", "http://116.62.39.220:3000"),
        ("xinda_erp_url_cloud", "https://xinda-erp-14382.app.workbuddy.host"),
    ]

    /// 与 MainViewController 同一套地址记忆规则，取当前 ERP 基址
    static func erpBaseURL() -> String {
        let d = UserDefaults.standard
        let active = d.string(forKey: activeSlotKey) ?? slots[0].0
        var base: String
        if let slot = slots.first(where: { $0.0 == active }) {
            base = d.string(forKey: slot.0) ?? slot.1
        } else {
            base = d.string(forKey: customURLKey) ?? slots[0].1
        }
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if !base.hasPrefix("http://") && !base.hasPrefix("https://") {
            base = "http://" + base
        }
        return base
    }

    /// 把 APNs device token 登记到 ECS（服务端 /apns/register，由 patch_erp_server.py 部署）
    static func reportToken(_ token: Data) {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        guard let url = URL(string: erpBaseURL() + "/apns/register") else { return }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "token": hex,
            "bundle_id": "com.xinda.erp",
            "platform": "ios",
        ])
        URLSession.shared.dataTask(with: req) { _, _, error in
            if let error = error {
                print("APNsClient reportToken failed: \(error.localizedDescription)")
            }
        }.resume()
    }

    /// 解析 BOT 消息里的 xindaerp://sync?d=<JSON> 链接
    static func parseScheme(_ url: URL) -> SyncResult? {
        guard url.scheme?.lowercased() == "xindaerp" else { return nil }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        guard comps.host?.lowercased() == "sync" else { return nil }
        guard let json = comps.queryItems?.first(where: { $0.name == "d" })?.value else { return nil }
        return SyncResult.parse(json)
    }
}
