import UIKit

/// 把阿龙那套 ANT / 多品牌只读 BMS 接进 ZYNPG 的设置页。
/// 只保留读取能力：连接、选板型、实时电压/电流/SOC/温度/压差，不写保护板参数。
final class BMSUIManager {
    static let shared = BMSUIManager()

    let client = ANTBMSClient.shared
    let enabledSwitch = UISwitch()
    let statusLabel = UILabel()
    let liveSummary = BMSLiveSummaryView()
    var onLog: ((String) -> Void)?
    private weak var visibleDevicesPage: SettingsPageController?

    private init() {
        enabledSwitch.isOn = UserDefaults.standard.bool(forKey: "antBMSEnabled")
        enabledSwitch.addTarget(self, action: #selector(toggleEnabled), for: .valueChanged)
        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        client.onChange = { [weak self] in self?.refresh() }
        client.onLog = { [weak self] message in
            guard let self else { return }
            self.onLog?(message)
            self.refresh()
        }
        refresh()
    }

    /// 冷启动时如果之前开过 BMS，直接后台回连，不需要先进设置页。
    func startIfConfigured() {
        BMSBootstrapper.startIfConfigured()
        refresh()
    }

    var summaryText: String {
        guard enabledSwitch.isOn else { return "未开启" }
        let name = client.selectedName
        return name == "未选择" ? client.status : "\(name) · \(client.status)"
    }

    func settingsPage() -> SettingsPageController {
        SettingsPageController(title: "电池与 BMS") { [unowned self] in
            var sections: [SettingsSection] = [
                SettingsSection("电池与保护板", [
                    .control("读取并显示 BMS", icon: ("battery.100", .systemGreen), self.enabledSwitch),
                    .note(self.statusLabel),
                    .page("连接设备", icon: ("antenna.radiowaves.left.and.right", .systemBlue),
                          detail: { [unowned self] in self.client.selectedName }) { [unowned self] in
                        self.devicesPage()
                    }
                ]),
                SettingsSection("实时电池", footer: "实时参数只显示最近 5 秒内的有效数据；锁屏或 BLE 断开后保留最后一次读数最多 5 分钟。", [
                    .view(self.liveSummary)
                ]),
                SettingsSection("显示与记录", [
                    .page("板型与支持范围", icon: ("cpu", .systemBlue),
                          detail: { [unowned self] in self.client.selectedFamily.title }) { [unowned self] in
                        self.familyPage()
                    },
                    .page("电池详情", icon: ("list.bullet.rectangle", .systemGray)) { [unowned self] in
                        self.detailsPage()
                    }
                ])
            ]
            if !self.enabledSwitch.isOn {
                sections.insert(SettingsSection(footer: "开启后才会扫描并连接保护板。BMS 只读，不修改任何保护板参数。", [
                    .action("开启读取并查找设备", icon: ("antenna.radiowaves.left.and.right", .systemBlue)) { [unowned self] in
                        self.enabledSwitch.setOn(true, animated: true)
                        self.toggleEnabled()
                    }
                ]), at: 1)
            }
            return sections
        }
    }

    private func devicesPage() -> SettingsPageController {
        let page = SettingsPageController(title: "BMS 连接设备") { [unowned self] in
            var sections = [SettingsSection("当前设备", [
                .info("已记住的设备", self.client.selectedName),
                .note(self.statusLabel)
            ])]
            guard self.enabledSwitch.isOn else {
                sections.append(SettingsSection(footer: "开启读取后搜索并选择自己的保护板或电量计。", [
                    .action("开启读取并查找设备", icon: ("antenna.radiowaves.left.and.right", .systemBlue)) { [unowned self] in
                        self.enabledSwitch.setOn(true, animated: true)
                        self.toggleEnabled()
                    }
                ]))
                return sections
            }
            sections.append(SettingsSection(footer: "选择设备后先核对板型与实时读数。连接不上时，先断开其他 BMS App。", [
                .action("扫描附近 BMS", icon: ("antenna.radiowaves.left.and.right", .systemBlue)) { [unowned self] in
                    self.client.scan()
                },
                .action("忘记当前 BMS", icon: ("trash", .systemRed), destructive: true) { [unowned self] in
                    self.client.forget()
                    self.refresh()
                }
            ]))
            let devices = self.client.devices.map { device in
                SettingsRow.action(device.name, icon: ("dot.radiowaves.left.and.right", .systemTeal),
                                   detail: { "\(device.rssi) dBm" }) { [unowned self] in
                    self.chooseFamily(for: device)
                }
            }
            sections.append(SettingsSection("附近设备", footer: "名称和服务只提供板型提示。收到所选协议的有效实时数据后才算连接成功。",
                                            devices.isEmpty ? [.info("暂无设备", "点击上方扫描")] : devices))
            return sections
        }
        visibleDevicesPage = page
        page.onLeave = { [weak self, weak page] in
            if self?.visibleDevicesPage === page { self?.visibleDevicesPage = nil }
        }
        return page
    }

    private func familyPage() -> SettingsPageController {
        SettingsPageController(title: "板型与支持范围") { [unowned self] in
            var sections = [SettingsSection("当前设备", footer: self.client.selectedFamily.supportDescription, [
                .info("设备", self.client.selectedName),
                .info("协议型号", self.client.freshReading?.extraDetails["协议"] ?? self.client.selectedFamily.protocolDescription),
                .note(self.statusLabel)
            ])]
            if self.client.selectedID != nil {
                let rows = BMSFamily.allCases.map { family -> SettingsRow in
                    var row = SettingsRow.action(family.title, icon: ("cpu", .systemBlue),
                                                 detail: { family.protocolDescription }) { [unowned self] in
                        self.client.setFamily(family)
                        self.refresh()
                    }
                    row.checked = { [unowned self] in self.client.selectedFamily == family }
                    row.subtitle = { family.supportDescription }
                    return row
                }
                sections.append(SettingsSection("指定当前设备板型",
                                                footer: "更改后按所选协议重新连接。各品牌仅接入实时读取，不提供改参数、校准或 MOS 开关。",
                                                rows))
            } else {
                sections.append(SettingsSection("支持范围", BMSFamily.allCases.map {
                    .info($0.title, $0.supportDescription)
                }))
            }
            return sections
        }
    }

    private func detailsPage() -> SettingsPageController {
        SettingsPageController(title: "电池详情") { [unowned self] in
            [SettingsSection("实时参数", footer: "仅显示所选协议已返回的字段。蚂蚁、蓝宝和陆行保留原厂电流符号。", [
                .note(self.detailLabel())
            ])]
        }
    }

    private func chooseFamily(for device: ANTBMSClient.Device) {
        let suggested = device.family
        let sheet = UIAlertController(title: "确认保护板型号",
                                      message: "名称和服务只能提供提示，请按实际保护板选择。连接后核对读数再保存到此设备。",
                                      preferredStyle: .actionSheet)
        let ordered = BMSFamily.allCases.sorted { left, right in
            if left == suggested { return true }
            if right == suggested { return false }
            return left.title < right.title
        }
        for family in ordered {
            sheet.addAction(UIAlertAction(title: family.title, style: .default) { [weak self] _ in
                guard let self else { return }
                _ = self.client.select(device.id, family: family)
                self.refresh()
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = enabledSwitch
            popover.sourceRect = enabledSwitch.bounds
        }
        topViewController()?.present(sheet, animated: true)
    }

    @objc private func toggleEnabled() {
        UserDefaults.standard.set(enabledSwitch.isOn, forKey: "antBMSEnabled")
        if enabledSwitch.isOn {
            client.start()
        } else {
            client.stop()
            BMSLiveStore.shared.clear()
        }
        refresh()
    }

    private func refresh() {
        statusLabel.text = client.status
        liveSummary.update(client.displayReading)
        BMSLiveStore.shared.update(client.displayReading, enabled: enabledSwitch.isOn)
        // 设备扫描结果变化时，让当前打开的设备列表立即重建行。
        visibleDevicesPage?.reload()
        // 让当前打开的 BMS 设置页重新取行数据。
        NotificationCenter.default.post(name: StatusLabel.didChange, object: statusLabel)
    }

    private func detailLabel() -> UILabel {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        guard let reading = client.freshReading else {
            label.text = "暂无实时数据。"
            return label
        }
        var lines = [
            "板型：\(reading.family.title)",
            "总压：\(String(format: "%.2f", reading.voltage)) V",
            "电流：\(String(format: "%+.1f", reading.current)) A",
            "功率：\(reading.power) W",
            "电量：\(reading.stateOfCharge)%",
            "剩余容量：\(String(format: "%.1f", reading.remainingAh)) Ah",
            "额定容量：\(String(format: "%.1f", reading.capacityAh)) Ah"
        ]
        if let temperature = reading.maximumTemperature {
            lines.append("最高温度：\(String(format: "%.0f", temperature)) °C")
        }
        if let delta = reading.cellDelta {
            lines.append("单体压差：\(String(format: "%.0f", delta * 1000)) mV")
        }
        if !reading.cells.isEmpty {
            lines.append("单体：\(reading.cells.compactMap { $0 }.map { String(format: "%.2f", $0) }.joined(separator: " / ")) V")
        }
        label.text = lines.joined(separator: "\n")
        return label
    }

    private func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        if let navigation = top as? UINavigationController { return navigation.visibleViewController }
        return top
    }
}
