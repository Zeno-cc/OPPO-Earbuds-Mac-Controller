import Foundation
import BudsCore

extension Notification.Name {
    static let hudStyleDidChange = Notification.Name("hudStyleDidChange")
}

enum HUDStyle: String, CaseIterable {
    case automatic, floating, classic

    static let defaultsKey = "hudStyle"

    static var current: HUDStyle {
        get { read(from: .standard) }
        set { newValue.save(to: .standard, center: .default) }
    }

    var title: String {
        switch self {
        case .automatic: return L10n.t("自动")
        case .floating: return L10n.t("始终悬浮")
        case .classic: return L10n.t("经典右上角")
        }
    }

    static func read(from defaults: UserDefaults) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .automatic
    }

    func save(to defaults: UserDefaults, center: NotificationCenter) {
        guard self != Self.read(from: defaults) else { return }
        defaults.set(rawValue, forKey: Self.defaultsKey)
        center.post(name: .hudStyleDidChange, object: nil)
    }
}
