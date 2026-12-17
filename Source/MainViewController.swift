import UIKit
import WebKit

/// 信达 ERP：一个 App 两个系统（ERP / 网站），原生顶部按钮 + 宫格入口来回切换。
/// ERP 数据源在服务器，本机只负责显示；网站是一个用户自定义的网址。
/// 安全：切到「网站」系统需输入切换密码（666），回 ERP 不设限。
class MainViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {

    private var webView: WKWebView!

    // 老版本只存一个地址，升级后用它做迁移，不再作为日常读写键
    private let legacyServerURLKey = "xinda_erp_server_url"
    private let activeSlotKey = "xinda_erp_active_slot"
    private let customURLKey = "xinda_erp_url_custom"
    private let siteURLKey = "xinda_erp_site_url"

    /// 切换到「网站」系统的密码
    private let switchPassword = "666"

    /// 每个 ERP 服务器槽位各自记住自己的地址：改了云端地址后切到 ECS 再切回来，仍是改过的地址
    private struct ServerSlot {
        let name: String
        let key: String
        let fallback: String
    }
    private let slots: [ServerSlot] = [
        ServerSlot(name: "ECS 版", key: "xinda_erp_url_ecs", fallback: "http://116.62.39.220:3000"),
        ServerSlot(name: "云端版", key: "xinda_erp_url_cloud", fallback: "https://xinda-erp-14382.app.workbuddy.host"),
    ]

    // 两个系统用不同 UA：ERP 用桌面 UA + 移动版标识；网站用标准 iPhone UA 显示手机版
    private let erpUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15 XindaMobileApp/1.0"
    private let siteUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// 当前是否在网站系统。不持久化：每次冷启动强制回 ERP + ECS
    private var inSiteMode = false

    /// 点击通知冷启动时，WebView 要等广告规则编译完才创建，先暂存目标页
    private var pendingPage: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        migrateLegacyURLIfNeeded()
        // 冷启动强制回 ECS（不记忆上次的槽位和系统）
        UserDefaults.standard.set(slots[0].key, forKey: activeSlotKey)
        inSiteMode = false
        setupNavigationBar()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOpenPage(_:)),
            name: ReminderManager.openPageNotification,
            object: nil
        )
        // 广告拦截规则编译是异步的：编译完再建 WebView 并加载，确保规则在首次加载前已注入
        AdBlocker.compileIfNeeded { [weak self] ruleList in
            guard let self = self else { return }
            self.setupWebView(with: ruleList)
            // 若来自点击每日提醒通知，直接落到目标页，不要先加载首页再跳（避免多余导航/-999）
            if let page = self.pendingPage {
                self.pendingPage = nil
                self.openPage(page)
            } else {
                self.loadServer()
            }
        }
    }

    /// 点击通知后打开指定 ERP 页面；WebView 尚未创建时先暂存
    @objc private func handleOpenPage(_ note: Notification) {
        guard let page = note.userInfo?["page"] as? String else { return }
        guard webView != nil else {
            pendingPage = page
            return
        }
        openPage(page)
    }

    private func openPage(_ key: String) {
        if inSiteMode {
            inSiteMode = false
            updateSystemButton()
        }
        webView.customUserAgent = erpUA
        var base = currentURL().trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        loadString(base + "/page/" + key)
    }

    /// 老版本只有一个全局地址键；升级后把它归到对应槽位，避免用户改过的地址丢失
    private func migrateLegacyURLIfNeeded() {
        let d = UserDefaults.standard
        guard d.string(forKey: activeSlotKey) == nil,
              let old = d.string(forKey: legacyServerURLKey), !old.isEmpty else { return }
        if old.contains("116.62.39.220") {
            d.set(slots[0].key, forKey: activeSlotKey)
        } else {
            d.set(old, forKey: slots[1].key)
            d.set(slots[1].key, forKey: activeSlotKey)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard webView != nil else { return }   // 规则异步编译期间 WebView 可能尚未创建
        let top = statusBarHeight()
        let bottom = view.safeAreaInsets.bottom
        let inset = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
        if webView.scrollView.contentInset != inset {
            webView.scrollView.contentInset = inset
        }
    }

    private func statusBarHeight() -> CGFloat {
        if #available(iOS 13.0, *) {
            return view.window?.windowScene?.statusBarManager?.statusBarFrame.height ?? 44
        }
        return UIApplication.shared.statusBarFrame.height
    }

    // MARK: - UI

    private func setupNavigationBar() {
        title = ""
        let nav = navigationController?.navigationBar
        nav?.setBackgroundImage(UIImage(), for: .default)
        nav?.shadowImage = UIImage()
        nav?.isTranslucent = true
        nav?.prefersLargeTitles = false
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "切换", style: .plain, target: self, action: #selector(toggleSystem))
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(barButtonSystemItem: .refresh, target: self, action: #selector(reloadPage)),
            UIBarButtonItem(title: "设置", style: .plain, target: self, action: #selector(showSettings)),
        ]
        updateSystemButton()
    }

    private func updateSystemButton() {
        navigationItem.leftBarButtonItem?.title = inSiteMode ? "回 ERP" : "切换"
    }

    private func setupWebView(with ruleList: WKContentRuleList?) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // 注入广告拦截规则（对 ERP 与「网站」两个系统都生效）
        if let ruleList = ruleList {
            config.userContentController.add(ruleList)
        }

        webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.customUserAgent = erpUA
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    // MARK: - 系统切换

    @objc private func toggleSystem() {
        if inSiteMode {
            switchToERP()          // 回主系统不设限
        } else {
            switchToSite()         // 切到网站需密码
        }
    }

    /// 切到「网站」系统的唯一入口：先校验密码，通过后才真正切换。
    /// 顶部按钮、设置菜单、宫格 xinda://site 都走这里，无法绕过。
    private func switchToSite() {
        let alert = UIAlertController(
            title: "系统切换",
            message: "请输入切换密码",
            preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "切换密码"
            field.isSecureTextEntry = true
            field.keyboardType = .numberPad
            field.textAlignment = .center
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self, weak alert] _ in
            let input = alert?.textFields?.first?.text ?? ""
            guard let self = self else { return }
            guard input == self.switchPassword else {
                self.showMessage("密码错误，无法切换", title: "切换已取消")
                return
            }
            self.performSiteSwitch()
        })
        present(alert, animated: true)
    }

    /// 密码已通过后执行：有地址直接切，没地址先让用户填（填完不再重复要密码）
    private func performSiteSwitch() {
        let saved = UserDefaults.standard.string(forKey: siteURLKey) ?? ""
        if saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showSiteURLInput(autoSwitch: true)
            return
        }
        inSiteMode = true
        updateSystemButton()
        webView.customUserAgent = siteUA
        loadString(saved)
    }

    private func switchToERP() {
        inSiteMode = false
        updateSystemButton()
        loadServer()
    }

    // MARK: - 地址与加载

    private var activeSlot: ServerSlot? {
        let active = UserDefaults.standard.string(forKey: activeSlotKey) ?? slots[0].key
        return slots.first(where: { $0.key == active })
    }

    private var activeSlotName: String {
        activeSlot?.name ?? "自定义"
    }

    private func currentURL() -> String {
        let d = UserDefaults.standard
        if let slot = activeSlot {
            return d.string(forKey: slot.key) ?? slot.fallback
        }
        return d.string(forKey: customURLKey) ?? slots[0].fallback
    }

    private func loadServer() {
        webView.customUserAgent = erpUA
        loadString(currentURL())
    }

    private func loadString(_ text0: String) {
        var text = text0.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.hasPrefix("http://") && !text.hasPrefix("https://") {
            text = "http://" + text
        }
        guard let url = URL(string: text) else {
            showMessage("地址无效，请到右上角设置检查")
            return
        }
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    @objc private func reloadPage() {
        if inSiteMode {
            webView.customUserAgent = siteUA
            webView.reload()
        } else {
            loadServer()
        }
    }

    // MARK: - 设置

    @objc private func showSettings() {
        let sys = inSiteMode ? "网站" : "ERP【\(activeSlotName)】"
        let sheet = UIAlertController(
            title: "系统设置",
            message: "当前系统：\(sys)\n\(inSiteMode ? (UserDefaults.standard.string(forKey: siteURLKey) ?? "") : currentURL())",
            preferredStyle: .actionSheet
        )

        sheet.addAction(UIAlertAction(title: "系统切换（ERP ⇄ 网站）", style: .default) { [weak self] _ in
            self?.toggleSystem()
        })
        for slot in slots {
            let name = "ERP - \(slot.name)"
            sheet.addAction(UIAlertAction(title: name, style: .default) { [weak self] _ in
                self?.selectSlot(slot)
            })
        }
        sheet.addAction(UIAlertAction(title: "自定义 ERP 地址…", style: .default) { [weak self] _ in
            self?.showCustomURLInput()
        })
        sheet.addAction(UIAlertAction(title: "设置网站地址…", style: .default) { [weak self] _ in
            self?.showSiteURLInput(autoSwitch: false)
        })
        sheet.addAction(UIAlertAction(title: "每日提醒…", style: .default) { [weak self] _ in
            self?.showReminderSettings()
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))

        if let pop = sheet.popoverPresentationController {
            pop.barButtonItem = navigationItem.rightBarButtonItems?.last
        }
        present(sheet, animated: true)
    }

    /// 切换 ERP 槽位只改"当前用哪个"，不动各槽位已保存的地址
    private func selectSlot(_ slot: ServerSlot) {
        UserDefaults.standard.set(slot.key, forKey: activeSlotKey)
        if inSiteMode {
            inSiteMode = false
            updateSystemButton()
        }
        loadServer()
    }

    private func showCustomURLInput() {
        let alert = UIAlertController(
            title: "自定义 ERP 地址",
            message: "保存后将归入【\(activeSlotName)】，切走再切回仍用这个地址",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.text = self.currentURL()
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存并连接", style: .default) { [weak self] _ in
            guard let text = alert.textFields?.first?.text,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self?.saveCurrentSlotURL(text)
        })
        present(alert, animated: true)
    }

    /// autoSwitch=true：来自「切换」流程（密码已通过），保存后直接进网站系统；
    /// autoSwitch=false：来自「设置 → 设置网站地址」，只保存，不触发切换。
    private func showSiteURLInput(autoSwitch: Bool) {
        let alert = UIAlertController(
            title: "网站地址",
            message: autoSwitch
                ? "首次使用，请输入你收藏的网站地址"
                : "输入你收藏的网站地址；保存后点顶部「切换」进入",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.text = UserDefaults.standard.string(forKey: self.siteURLKey)
            field.placeholder = "https://example.com"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: autoSwitch ? "保存并切换" : "保存", style: .default) { [weak self] _ in
            guard let text = alert.textFields?.first?.text,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let self = self else { return }
            UserDefaults.standard.set(text, forKey: self.siteURLKey)
            if autoSwitch { self.performSiteSwitch() }
        })
        present(alert, animated: true)
    }

    /// 自定义 ERP 地址写入当前槽位（这样改的就是"云端版"自己的地址，不会被默认值覆盖）
    private func saveCurrentSlotURL(_ url: String) {
        let d = UserDefaults.standard
        if let slot = activeSlot {
            d.set(url, forKey: slot.key)
        } else {
            d.set(url, forKey: customURLKey)
        }
        if inSiteMode {
            inSiteMode = false
            updateSystemButton()
        }
        loadServer()
    }

    // MARK: - 每日提醒（本地通知）

    private func showReminderSettings() {
        let d = UserDefaults.standard
        let enabled = ReminderManager.isEnabled
        let hour = d.integer(forKey: ReminderManager.hourKey)
        let minute = d.integer(forKey: ReminderManager.minuteKey)
        let page = d.string(forKey: ReminderManager.pageKey) ?? ReminderManager.defaultPage
        let timeText = String(format: "%02d:%02d", hour, minute)
        let message = enabled
            ? "已开启：每天 \(timeText) 弹出通知栏提醒，点击后打开【\(pageName(page))】"
            : "当前关闭。选一个时间即可开启（系统通知栏横幅，无需后台权限/推送证书）"

        let sheet = UIAlertController(title: "每日提醒", message: message, preferredStyle: .actionSheet)
        for h in [6, 7, 8, 9, 20] {
            let title = String(format: "每天 %02d:00", h)
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.enableReminder(hour: h, minute: 0)
            })
        }
        sheet.addAction(UIAlertAction(title: "提醒后打开页面…", style: .default) { [weak self] _ in
            self?.showReminderPagePicker()
        })
        if enabled {
            sheet.addAction(UIAlertAction(title: "关闭每日提醒", style: .destructive) { [weak self] _ in
                d.set(false, forKey: ReminderManager.enabledKey)
                ReminderManager.cancel()
                self?.showMessage("每日提醒已关闭", title: "每日提醒")
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.barButtonItem = navigationItem.rightBarButtonItems?.last
        }
        present(sheet, animated: true)
    }

    private func enableReminder(hour: Int, minute: Int) {
        ReminderManager.requestAuthorization { [weak self] granted in
            guard let self = self else { return }
            guard granted else {
                self.showMessage("通知权限未开启，请到「设置 → 通知 → 信达ERP」允许通知后再试", title: "无法开启提醒")
                return
            }
            let d = UserDefaults.standard
            d.set(true, forKey: ReminderManager.enabledKey)
            d.set(hour, forKey: ReminderManager.hourKey)
            d.set(minute, forKey: ReminderManager.minuteKey)
            ReminderManager.apply()
            self.showMessage(
                "已开启：每天 \(String(format: "%02d:%02d", hour, minute)) 提醒，点击通知直接打开【\(self.pageName(d.string(forKey: ReminderManager.pageKey) ?? ReminderManager.defaultPage))】",
                title: "每日提醒"
            )
        }
    }

    private func showReminderPagePicker() {
        let sheet = UIAlertController(
            title: "提醒后打开页面",
            message: "点击通知时直接跳到该页（沿用已保存的 ERP 地址与登录态）",
            preferredStyle: .actionSheet
        )
        let pages: [(String, String)] = [
            ("dashboard", "工作台"),
            ("receive", "入库"),
            ("inventory", "库存"),
            ("report", "报表"),
        ]
        for (key, name) in pages {
            sheet.addAction(UIAlertAction(title: name, style: .default) { [weak self] _ in
                UserDefaults.standard.set(key, forKey: ReminderManager.pageKey)
                if ReminderManager.isEnabled { ReminderManager.apply() }
                self?.showMessage("提醒后将打开【\(name)】", title: "每日提醒")
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.barButtonItem = navigationItem.rightBarButtonItems?.last
        }
        present(sheet, animated: true)
    }

    private func pageName(_ key: String) -> String {
        switch key {
        case "dashboard": return "工作台"
        case "receive": return "入库"
        case "inventory": return "库存"
        case "report": return "报表"
        default: return "工作台"
        }
    }

    // MARK: - 提示

    private func showMessage(_ message: String, title: String = "提示") {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }

    // MARK: - WKNavigationDelegate

    /// 拦截网页里"网站"宫格按钮发出的 xinda://site 自定义协议，切到网站系统
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, url.scheme?.lowercased() == "xinda" {
            switch url.host?.lowercased() ?? "" {
            case "site": switchToSite()
            case "erp": switchToERP()
            default: break
            }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if isCancelledError(error) { return }
        showConnectError(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if isCancelledError(error) { return }
        showConnectError(error)
    }

    /// -999 = NSURLErrorCancelled：新导航开始或 stopLoading 时旧请求被取消，属于正常现象，不应弹"连接失败"
    private func isCancelledError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    private func showConnectError(_ error: Error) {
        let alert = UIAlertController(
            title: "连接失败",
            message: "\(error.localizedDescription)\n\n请检查网络，或到右上角\"设置\"更换服务器地址",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in self?.reloadPage() })
        alert.addAction(UIAlertAction(title: "设置", style: .default) { [weak self] _ in self?.showSettings() })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - WKUIDelegate（处理 JS 的 alert/confirm）

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}
