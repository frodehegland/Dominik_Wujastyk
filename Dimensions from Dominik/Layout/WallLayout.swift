import Foundation

/// A stroke rectangle in panel-local metres: `x` is the left edge, `y` the top edge.
nonisolated struct StrokeRect: Sendable {
    var x: Float
    var y: Float
    var width: Float
}

/// The area a chapter occupies on its panel, in panel-local metres.
nonisolated struct ChapterBlock: Sendable {
    let chapter: Int
    let top: Float
    let bottom: Float
    let left: Float
    let right: Float

    var width: Float { right - left }
    var height: Float { top - bottom }
    var centre: SIMD2<Float> { [(left + right) / 2, (top + bottom) / 2] }
}

nonisolated struct WallPanel: Sendable {
    let section: Int
    let name: String
    let width: Float
    let height: Float
    /// Angle of the panel centre around the viewer, radians; 0 is straight ahead, positive to the right.
    let angle: Float
    /// Length of one letter in metres, fitted so the whole section fills the panel.
    let letterUnit: Float
    let rowPitch: Float
    let strokeHeight: Float
    /// Strokes per layer, indexed by `Layer.rawValue`.
    let strokes: [[StrokeRect]]
    /// Hairlines on the text plane under every added, dropped or altered slot.
    let ghosts: [StrokeRect]
    let ghostHeight: Float
    let blocks: [ChapterBlock]
}

/// Overview of the whole text: one panel per section on an arc around the viewer.
nonisolated struct WallLayout: Sendable {
    static let radius: Float = 2.0
    static let arcDegrees: Float = 150
    static let panelHeight: Float = 1.4
    /// Height of the panel centres above the floor, slightly below standing eye height.
    static let centreHeight: Float = 1.35
    static let panelGap: Float = 0.06

    // Proportions, in letter units, of the stroke flow (after the web page's canvas).
    static let rowPitchLetters: Float = 3.2
    static let strokeLetters: Float = 2.0
    static let wordGapLetters: Float = 1.0
    static let chapterGapLetters: Float = 3.0
    static let ghostLetters: Float = 0.3

    let panels: [WallPanel]

    init(data: TracesData) {
        let groups = data.sections.map { section in
            (section, data.chapters.filter { $0.section == section.id })
        }.filter { !$0.1.isEmpty }

        let itemCounts = groups.map { $0.1.reduce(0) { $0 + $1.items.count } }
        let totalItems = Float(max(itemCounts.reduce(0, +), 1))
        let arc = Self.arcDegrees * .pi / 180
        let available = Self.radius * arc - Self.panelGap * Float(max(groups.count - 1, 0))

        var panels: [WallPanel] = []
        var cursor = -arc / 2
        for (index, (section, chapters)) in groups.enumerated() {
            let width = available * Float(itemCounts[index]) / totalItems
            let angle = cursor + width / 2 / Self.radius
            cursor += (width + Self.panelGap) / Self.radius
            panels.append(Self.layoutPanel(section: section, chapters: chapters, width: width, angle: angle))
        }
        self.panels = panels
    }

    /// Slot width of an item in letters: the wider of its two forms.
    static func slotLetters(_ item: WordItem) -> Int {
        max(DepthModel.letters(item.earlier), DepthModel.letters(item.later), 1)
    }

    private static func layoutPanel(section: TextSection, chapters: [Chapter], width: Float, angle: Float) -> WallPanel {
        let height = panelHeight
        let unit = fitLetterUnit(chapters: chapters, width: width, height: height)
        let pitch = unit * rowPitchLetters
        let strokeHeight = unit * strokeLetters
        let ghostHeight = unit * ghostLetters

        var strokes = Array(repeating: [StrokeRect](), count: Layer.allCases.count)
        var ghosts: [StrokeRect] = []
        var blocks: [ChapterBlock] = []
        let left = -width / 2
        let top = height / 2

        flow(chapters: chapters, width: width, unit: unit) { item, x, y in
            let px = left + x
            let py = top - y
            for (layer, text) in DepthModel.layers(for: item) {
                let w = Float(max(DepthModel.letters(text), 1)) * unit
                strokes[layer.rawValue].append(StrokeRect(x: px, y: py, width: w))
            }
            if item.change != .kept {
                let slot = Float(slotLetters(item)) * unit
                ghosts.append(StrokeRect(x: px, y: py - strokeHeight - ghostHeight, width: slot))
            }
        } chapterEnded: { chapter, startY, endY in
            blocks.append(ChapterBlock(chapter: chapter.id, top: top - startY, bottom: top - endY,
                                       left: left, right: -left))
        }

        return WallPanel(section: section.id, name: section.name, width: width, height: height,
                         angle: angle, letterUnit: unit, rowPitch: pitch, strokeHeight: strokeHeight,
                         strokes: strokes, ghosts: ghosts, ghostHeight: ghostHeight, blocks: blocks)
    }

    /// Largest letter unit for which the section's strokes fit the panel.
    private static func fitLetterUnit(chapters: [Chapter], width: Float, height: Float) -> Float {
        var low: Float = 0.000_01
        var high: Float = 0.05
        for _ in 0..<32 {
            let mid = (low + high) / 2
            if flow(chapters: chapters, width: width, unit: mid) <= height {
                low = mid
            } else {
                high = mid
            }
        }
        return low
    }

    /// Flows items left to right in rows, chapters top to bottom. Returns the height used.
    ///
    /// `x` and `y` passed to `place` are measured from the panel's top-left corner, y downwards.
    @discardableResult
    private static func flow(chapters: [Chapter], width: Float, unit: Float,
                             place: ((WordItem, Float, Float) -> Void)? = nil,
                             chapterEnded: ((Chapter, Float, Float) -> Void)? = nil) -> Float {
        let pitch = unit * rowPitchLetters
        let gap = unit * wordGapLetters
        var y: Float = 0
        for (index, chapter) in chapters.enumerated() {
            if index > 0 { y += unit * chapterGapLetters }
            let startY = y
            var x: Float = 0
            for item in chapter.items {
                let w = Float(slotLetters(item)) * unit
                if x > 0 && x + w > width {
                    x = 0
                    y += pitch
                }
                place?(item, x, y)
                x += w + gap
            }
            y += pitch
            chapterEnded?(chapter, startY, y)
        }
        return y
    }
}
