import AppKit

enum HUDExpansionPhase: Equatable {
    case container
    case battery
    case complete
}

enum HUDCollapsePhase: Equatable {
    case content
    case container
}

enum HUDPresentationState: Equatable {
    case hidden
    case compact
    case expanding(HUDExpansionPhase)
    case expanded
    case collapsing(HUDCollapsePhase)
    case dismissing
    case fadingExpanded

    var usesExpandedGeometry: Bool {
        switch self {
        case .expanding, .expanded, .collapsing(.content), .fadingExpanded: true
        case .hidden, .compact, .collapsing(.container), .dismissing: false
        }
    }

    var keepsSecondaryLayout: Bool {
        switch self {
        case .expanding, .expanded, .collapsing(.content), .fadingExpanded: true
        case .hidden, .compact, .collapsing(.container), .dismissing: false
        }
    }

    var showsBattery: Bool {
        switch self {
        case .expanding(.battery), .expanding(.complete), .expanded, .fadingExpanded: true
        case .hidden, .compact, .expanding(.container), .collapsing, .dismissing: false
        }
    }

    var showsMode: Bool {
        switch self {
        case .expanding(.complete), .expanded, .fadingExpanded: true
        case .hidden, .compact, .expanding, .collapsing, .dismissing: false
        }
    }
}

struct HUDPresentationLifecycle {
    private(set) var state: HUDPresentationState = .hidden
    private(set) var reduceMotion = false

    @discardableResult
    mutating func start(reduceMotion: Bool = false) -> HUDPresentationState {
        self.reduceMotion = reduceMotion
        state = reduceMotion ? .expanded : .compact
        return state
    }

    @discardableResult
    mutating func restartExpansion(preservingExpandedContent: Bool = false) -> HUDPresentationState {
        state = reduceMotion || preservingExpandedContent ? .expanded : .expanding(.container)
        return state
    }

    /// Keep the current presentation reduced even if the preference is switched back off.
    /// The next presentation reads the current preference afresh.
    @discardableResult
    mutating func enableReducedMotion() -> HUDPresentationState {
        reduceMotion = true
        switch state {
        case .hidden: break
        case .collapsing, .dismissing, .fadingExpanded: state = .fadingExpanded
        default: state = .expanded
        }
        return state
    }

    @discardableResult
    mutating func beginDismissal() -> HUDPresentationState {
        state = reduceMotion ? .fadingExpanded : .dismissing
        return state
    }

    @discardableResult
    mutating func advance() -> HUDPresentationState {
        switch state {
        case .hidden:
            state = .compact
        case .compact:
            state = .expanding(.container)
        case .expanding(.container):
            state = .expanding(.battery)
        case .expanding(.battery):
            state = .expanding(.complete)
        case .expanding(.complete):
            state = .expanded
        case .expanded:
            state = reduceMotion ? .fadingExpanded : .collapsing(.content)
        case .collapsing(.content):
            state = .collapsing(.container)
        case .collapsing(.container):
            state = .dismissing
        case .dismissing, .fadingExpanded:
            state = .hidden
        }
        return state
    }
}

enum HUDPanelLayout {
    // The attached outline adds a 12 pt shoulder on each side.
    static let attachedCanvas = NSSize(width: 256, height: 58)

    static func attachedSize(for event: ConnectionHUDEvent) -> NSSize {
        event == .unexpectedDisconnected ? NSSize(width: 232, height: 44) : attachedCanvas
    }

    static let maximumSize = NSSize(width: 350, height: 120)
    static let compactSize = NSSize(width: 268, height: 64)

    static func expandedSize(
        event: ConnectionHUDEvent,
        hasBattery: Bool,
        hasMode: Bool
    ) -> NSSize {
        if event == .unexpectedDisconnected {
            return NSSize(width: 330, height: 92)
        }
        if hasBattery && hasMode {
            return maximumSize
        }
        if hasBattery || hasMode {
            return NSSize(width: 350, height: 108)
        }
        return NSSize(width: 330, height: 92)
    }
}
