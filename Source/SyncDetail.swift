import UIKit

// MARK: - 补录结果数据模型（与服务端 apns_push.build_payload 输出的 sync_json 一一对应）

struct SyncCar: Codable {
    let plate: String
    let material: String
    let arrived: Double
    let ordered: Double
    let serial: String
}

struct SyncResult: Codable {
    let status: String            // "ok" / "fail"
    let runAt: String             // "2026-12-17 21:51"
    let orderNo: String           // "RK20261217-010"
    let date: String              // "2026-12-17"
    let supplier: String
    let cars: [SyncCar]
    let totalArrived: Double
    let variance: Double
    let message: String           // 成功时 "已入库"，失败时写错误原因

    enum CodingKeys: String, CodingKey {
        case status
        case runAt = "run_at"
        case orderNo = "order_no"
        case date
        case supplier
        case cars
        case totalArrived = "total_arrived"
        case variance
        case message
    }

    var isOK: Bool { status == "ok" }

    /// 通知栏概要：成功/失败 + 大体数据
    var summary: String {
        if isOK {
            return String(format: "成功｜%d车 %.3f吨 磅差%+.3f", cars.count, totalArrived, variance)
        }
        return "失败｜" + message
    }

    static func parse(_ json: String) -> SyncResult? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(SyncResult.self, from: data)
    }
}

// MARK: - App 内原生详情页（点击通知 / scheme 链接后展示）

final class SyncDetailViewController: UIViewController {

    private let result: SyncResult

    init(result: SyncResult) {
        self.result = result
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "补录详情"
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "关闭", style: .plain, target: self, action: #selector(closeTapped))

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor, constant: -32),
        ])

        stack.addArrangedSubview(statusCard())
        stack.addArrangedSubview(infoCard())

        if !result.cars.isEmpty {
            stack.addArrangedSubview(sectionLabel("逐车明细（\(result.cars.count) 车）"))
            for car in result.cars {
                stack.addArrangedSubview(carCard(car))
            }
        }
        if result.isOK {
            stack.addArrangedSubview(totalCard())
        }
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    // MARK: - 卡片

    private func statusCard() -> UIView {
        let card = makeCard()
        let title = UILabel()
        title.text = result.isOK ? "补录成功 · 已入库" : "补录失败"
        title.font = .systemFont(ofSize: 20, weight: .medium)
        title.textColor = result.isOK ? .systemGreen : .systemRed
        let sub = UILabel()
        sub.text = result.isOK ? result.summary : result.message
        sub.font = .systemFont(ofSize: 14)
        sub.textColor = .secondaryLabel
        sub.numberOfLines = 0
        return stack(card, [title, sub])
    }

    private func infoCard() -> UIView {
        let rows: [(String, String)] = [
            ("单号", result.orderNo),
            ("日期", result.date),
            ("供货单位", result.supplier),
            ("运行时间", result.runAt),
        ]
        return stack(makeCard(), rows.map { rowLabel($0.0, $0.1) })
    }

    private func carCard(_ car: SyncCar) -> UIView {
        let head = UILabel()
        head.text = "\(car.plate)  \(car.material)"
        head.font = .systemFont(ofSize: 16, weight: .medium)
        head.textColor = .label
        let qty = UILabel()
        qty.text = String(format: "到货 %.3f 吨（订购 %.3f）", car.arrived, car.ordered)
        qty.font = .systemFont(ofSize: 14)
        qty.textColor = .label
        let serial = UILabel()
        serial.text = "流水号 \(car.serial)"
        serial.font = .systemFont(ofSize: 13)
        serial.textColor = .secondaryLabel
        return stack(makeCard(), [head, qty, serial])
    }

    private func totalCard() -> UIView {
        let card = makeCard()
        let total = UILabel()
        total.text = String(format: "合计到货  %.3f 吨", result.totalArrived)
        total.font = .systemFont(ofSize: 17, weight: .medium)
        total.textColor = .label
        let diff = UILabel()
        diff.text = String(format: "磅差  %+.3f 吨", result.variance)
        diff.font = .systemFont(ofSize: 15)
        diff.textColor = abs(result.variance) < 0.0005 ? .systemGreen : .systemOrange
        return stack(card, [total, diff])
    }

    private func sectionLabel(_ text: String) -> UIView {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabel
        return label
    }

    private func rowLabel(_ key: String, _ value: String) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 12
        row.distribution = .equalSpacing
        let k = UILabel()
        k.text = key
        k.font = .systemFont(ofSize: 14)
        k.textColor = .secondaryLabel
        k.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        let v = UILabel()
        v.text = value
        v.font = .systemFont(ofSize: 14)
        v.textColor = .label
        v.textAlignment = .right
        v.numberOfLines = 0
        row.addArrangedSubview(k)
        row.addArrangedSubview(v)
        return row
    }

    private func makeCard() -> UIView {
        let v = UIView()
        v.backgroundColor = .secondarySystemBackground
        v.layer.cornerRadius = 12
        v.layoutMargins = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        return v
    }

    private func stack(_ card: UIView, _ children: [UIView]) -> UIView {
        let inner = UIStackView(arrangedSubviews: children)
        inner.axis = .vertical
        inner.spacing = 6
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.layoutMarginsGuide.topAnchor),
            inner.leadingAnchor.constraint(equalTo: card.layoutMarginsGuide.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: card.layoutMarginsGuide.trailingAnchor),
            inner.bottomAnchor.constraint(equalTo: card.layoutMarginsGuide.bottomAnchor),
        ])
        return card
    }

    /// 从任意当前界面弹出详情页（冷启动/前台/后台点击通知都可用）
    static func present(result: SyncResult) {
        DispatchQueue.main.async {
            // 优先用 AppDelegate 的 window；某些签名/启动场景下再退回 UIScene 查找
            var root = (UIApplication.shared.delegate as? AppDelegate)?.window?.rootViewController
            if root == nil {
                for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                    if let w = scene.windows.first(where: { $0.isKeyWindow }) {
                        root = w.rootViewController
                        break
                    }
                }
            }
            guard var top = root else { return }
            while let presented = top.presentedViewController { top = presented }
            let nav = UINavigationController(rootViewController: SyncDetailViewController(result: result))
            top.present(nav, animated: true)
        }
    }
}
