import BudsCore
import Foundation
import UserNotifications

final class BatteryNotificationCoordinator {
    private let suppliedCenter: UNUserNotificationCenter?
    // Resolve the OS service only when requesting permission or delivering an alert.
    // A session presentation (including hardware-free tests) needs neither.
    private lazy var center: UNUserNotificationCenter = suppliedCenter ?? .current()
    private var policy = BatteryNotificationPolicy()
    private(set) var isEnabled = false

    init(center: UNUserNotificationCenter? = nil) {
        suppliedCenter = center
    }

    func requestAuthorization(completion: @escaping @Sendable (Bool, Error?) -> Void) {
        center.requestAuthorization(options: [.alert, .sound], completionHandler: completion)
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        policy.reset()
    }

    func reset() {
        policy.reset()
    }

    func update(deviceName: String,
                state: BatteryState,
                suppressing suppressedComponents: Set<BatteryComponent> = []) {
        guard isEnabled,
              let alert = policy.evaluate(state, suppressing: suppressedComponents)
        else { return }

        let content = UNMutableNotificationContent()
        content.title = alert.severity == .critical
            ? L10n.pick(
                zh: "\(deviceName) 电量严重不足",
                en: "\(deviceName) Critically Low Battery",
                ru: "\(deviceName): критически низкий заряд")
            : L10n.pick(
                zh: "\(deviceName) 电量较低",
                en: "\(deviceName) Low Battery",
                ru: "\(deviceName): низкий заряд")
        content.body = alert.readings.map(Self.description).joined(separator: "，")
        content.sound = .default

        center.add(UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil))
    }

    private static func description(_ reading: BatteryAlertReading) -> String {
        let label: String
        switch reading.component {
        case .left: label = L10n.t("左耳")
        case .right: label = L10n.t("右耳")
        case .enclosure: label = L10n.t("充电盒")
        case .combined: label = L10n.t("耳机")
        }
        return "\(label) \(reading.level)%"
    }
}
