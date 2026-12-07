import CoreGraphics

/// The only place that knows how eras map to depth and opacity.
///
/// Each era sits at `position × spread` along z (+z towards the viewer): the present on the
/// text plane, the past behind it, prophecy in front. With the positions in storytime.json
/// running from −0.75 to +0.25, the spread is the total depth of the scene in metres.
nonisolated struct StoryDepth: Sendable, Equatable {
    static let maxSpread: Float = 2.0
    static let wallDefaultSpread: Float = 1.0
    static let pageDefaultSpread: Float = 1.0
    /// Opacity of eras far from the focused story time.
    static let faintOpacity: Float = 0.12
    /// How far (in era positions) the spotlight of a focused story time reaches.
    static let focusWidth: Float = 0.12

    /// Depth spread in metres.
    var spread: Float

    init(spread: Float) {
        self.spread = min(max(spread, 0), Self.maxSpread)
    }

    func z(for era: Era) -> Float {
        era.position * spread
    }

    /// Opacity of an era. With no focus every era is fully visible; with a focus (a story
    /// time, in era positions) eras near it stay bright and the rest fade. Nothing moves.
    static func opacity(for era: Era, focus: Float?) -> Float {
        guard let focus else { return 1 }
        let distance = abs(era.position - focus)
        return max(faintOpacity, 1 - distance / focusWidth * (1 - faintOpacity))
    }

    static func letters(_ text: String) -> Int {
        text.unicodeScalars.count
    }
}

nonisolated enum StoryPalette {
    static let muted = CGColor(srgbRed: 0xA9 / 255, green: 0xA5 / 255, blue: 0xB3 / 255, alpha: 1)
    static let ghost = CGColor(srgbRed: 0xA9 / 255, green: 0xA5 / 255, blue: 0xB3 / 255, alpha: 0.55)
}
