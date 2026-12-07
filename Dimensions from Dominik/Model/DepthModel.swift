import CoreGraphics

/// The five depth layers of the spatial rule. Raw values run from back (earliest) to front (latest).
nonisolated enum Layer: Int, CaseIterable, Sendable, Hashable {
    case dropped
    case alteredEarlier
    case kept
    case alteredLater
    case added

    /// The change type this layer shows; used for the per-change visibility toggles.
    var change: Change {
        switch self {
        case .dropped: .dropped
        case .alteredEarlier, .alteredLater: .altered
        case .kept: .kept
        case .added: .added
        }
    }

    /// -1 behind the text plane (earlier), 0 on it, +1 in front of it (later).
    var side: Float {
        switch self {
        case .dropped, .alteredEarlier: -1
        case .kept: 0
        case .alteredLater, .added: 1
        }
    }

    /// Distance from the plane as a fraction of the depth spread: altered words move half as far.
    var reach: Float {
        switch self {
        case .alteredEarlier, .alteredLater: 0.5
        case .dropped, .kept, .added: 1
        }
    }

    var label: String {
        switch self {
        case .dropped: "Dropped"
        case .alteredEarlier: "Altered (earlier form)"
        case .kept: "Kept"
        case .alteredLater: "Altered (later form)"
        case .added: "Added"
        }
    }
}

/// The only place that knows how layers map to depth and opacity.
///
/// Open decisions from the spec live here: kept words sit once on the middle plane, and
/// the past is far from the viewer (flip `direction` to reverse).
nonisolated struct DepthModel: Sendable, Equatable {
    static let maxSpread: Float = 0.30
    static let wallDefaultSpread: Float = 0.15
    static let pageDefaultSpread: Float = 0.06
    /// Opacity of the layers that do not belong to the current end of the timeline.
    static let faintOpacity: Float = 0.15

    /// +1: past far, present near. -1 reverses the timeline.
    static let direction: Float = 1

    /// Depth spread `D` in metres.
    var spread: Float

    init(spread: Float) {
        self.spread = min(max(spread, 0), Self.maxSpread)
    }

    /// z of a layer in metres, +z towards the viewer.
    func z(for layer: Layer) -> Float {
        Self.direction * layer.side * layer.reach * spread
    }

    /// Opacity of a layer at time `t` (0 = 878, 1 = 1938). Time never moves anything.
    static func opacity(for layer: Layer, at t: Float) -> Float {
        let t = min(max(t, 0), 1)
        let fade = 1 - faintOpacity
        if layer.side < 0 { return 1 - fade * t }
        if layer.side > 0 { return faintOpacity + fade * t }
        return 1
    }

    /// The layers an item draws into, each with the form shown there.
    static func layers(for item: WordItem) -> [(layer: Layer, text: String)] {
        switch item.change {
        case .kept:
            [(.kept, item.later ?? item.earlier ?? "")]
        case .altered:
            [(.alteredEarlier, item.earlier ?? ""), (.alteredLater, item.later ?? "")]
        case .added:
            [(.added, item.later ?? "")]
        case .dropped:
            [(.dropped, item.earlier ?? "")]
        }
    }

    /// Letter count used for slot widths on the Wall (matches the web page, which counts code points).
    static func letters(_ text: String?) -> Int {
        text?.unicodeScalars.count ?? 0
    }
}

/// Colours from the source page's dark-theme legend. Depth carries meaning; colour reinforces it.
nonisolated enum Palette {
    static let kept = CGColor(srgbRed: 0xEC / 255, green: 0xE8 / 255, blue: 0xDF / 255, alpha: 1)
    static let altered = CGColor(srgbRed: 0xF2 / 255, green: 0xB2 / 255, blue: 0x37 / 255, alpha: 1)
    static let added = CGColor(srgbRed: 0xFF / 255, green: 0x6B / 255, blue: 0x45 / 255, alpha: 1)
    static let dropped = CGColor(srgbRed: 0x87 / 255, green: 0x96 / 255, blue: 0xAD / 255, alpha: 1)
    static let ghost = CGColor(srgbRed: 0xA9 / 255, green: 0xA5 / 255, blue: 0xB3 / 255, alpha: 0.55)
    static let muted = CGColor(srgbRed: 0xA9 / 255, green: 0xA5 / 255, blue: 0xB3 / 255, alpha: 1)

    static func color(for layer: Layer) -> CGColor {
        switch layer {
        case .kept: kept
        case .alteredEarlier, .alteredLater: altered
        case .added: added
        case .dropped: dropped
        }
    }

    static func color(for change: Change) -> CGColor {
        switch change {
        case .kept: kept
        case .altered: altered
        case .added: added
        case .dropped: dropped
        }
    }
}
