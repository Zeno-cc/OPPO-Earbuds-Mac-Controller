import BudsCore

/// Placement evidence does not establish wearing or charging; no battery is required.
struct EarStatePresentation {
    let left: String?
    let right: String?

    init(placement: EarbudsPlacementState) {
        left = Self.label(L10n.t("左耳"), placement.left)
        right = Self.label(L10n.t("右耳"), placement.right)
    }

    private static func label(_ name: String, _ placement: BudsProtocol.BudPlacement?) -> String? {
        switch placement {
        case .inCase:
            return L10n.pick(zh: "\(name) · 盒内", en: "\(name) · In Case", ru: "\(name) · В кейсе")
        case .inUse:
            return L10n.pick(zh: "\(name) · 盒外", en: "\(name) · Out of Case", ru: "\(name) · Вне кейса")
        case nil: return nil
        }
    }
}
