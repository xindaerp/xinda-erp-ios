import WebKit

/// App 内嵌浏览器的广告拦截。
/// 使用 iOS 官方 WKContentRuleList：把广告/统计域名编译成内容拦截规则，
/// 注入到 WKWebView 的 userContentController。与 Safari 的 AdBlocker 扩展互相独立，
/// 因此对 App 内「网站」系统同样生效。
enum AdBlocker {

    private static let ruleIdentifier = "xinda_adblock_rules_v1"

    /// 常见广告 / 统计域名。按域名整段拦截其全部资源（脚本/图片/iframe/媒体），
    /// 只列第三方广告域名，不含网站主域名，避免误杀正常内容。
    private static let blockedDomains = [
        // Google 广告与统计
        "doubleclick.net", "googleadservices.com", "googlesyndication.com",
        "google-analytics.com", "pagead2.googlesyndication.com", "adservice.google.com",
        "admob.com", "googletagmanager.com",
        // 百度联盟 / 统计
        "cpro.baidu.com", "dup.baidustatic.com", "hm.baidu.com", "baidustatic.com",
        // 腾讯广告 / 统计
        "qzs.qq.com", "ad.qq.com", "ta.qq.com", "ping.qq.com",
        // 阿里妈妈 / 其他国内联盟
        "alimama.com", "ad.sogou.com", "cnzz.com", "umeng.com", "friendsays.com",
        "ad.360.cn", "pglue.cn", "snssdk.com"
    ]

    /// 编译规则列表。优先读取已缓存的编译结果；编译失败则降级为不拦截（不影响正常加载）。
    static func compileIfNeeded(completion: @escaping (WKContentRuleList?) -> Void) {
        guard let store = WKContentRuleListStore.default() else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        store.lookUpContentRuleList(forIdentifier: ruleIdentifier) { cached, _ in
            if let cached = cached {
                DispatchQueue.main.async { completion(cached) }
                return
            }
            let pattern = blockedDomains
                .map { NSRegularExpression.escapedPattern(for: $0) }
                .joined(separator: "|")
            let rules: [[String: Any]] = [
                ["trigger": ["url-filter": pattern],
                 "action": ["type": "block"]]
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: rules, options: []),
                  let json = String(data: data, encoding: .utf8) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            store.compileContentRuleList(forIdentifier: ruleIdentifier,
                                         encodedContentRuleList: json) { list, error in
                if let error = error {
                    print("[AdBlock] 规则编译失败: \(error.localizedDescription)")
                }
                DispatchQueue.main.async { completion(list) }
            }
        }
    }
}
