import CoreGraphics
import CoreText
import Foundation

/// Where one item sits on the Page, in texture pixels from the top-left of the chapter.
nonisolated struct PageWord: Sendable {
    let item: Int
    let line: Int
    let x: CGFloat
    let slotWidth: CGFloat
}

/// A unit id drawn in the left margin, e.g. "1.1.3".
nonisolated struct PageUnitLabel: Sendable {
    let unit: Int
    let line: Int
    /// True for units found only in the Nepalese edition.
    let earlierOnly: Bool
}

/// Typesets one chapter once; renderers and hit testing work from the recorded rects.
///
/// Measurement uses Core Text. Line breaking is done here rather than by Core Text, because
/// a slot must be as wide as the wider of the item's two forms and no layer may reflow.
nonisolated struct PageLayout: Sendable {
    // Physical size of the reading surface.
    static let surfaceWidth: Float = 0.9
    static let tileHeight: Float = 0.45
    static let viewportHeight: Float = 0.8

    // Texture size per tile and layer. The spec suggests 4096 × 2048; 2048 × 1024
    // (about 2,300 px per metre, above the headset's resolution at 1.2 m) keeps the
    // five layers of the visible tiles within a reasonable memory budget.
    static let tilePixelWidth = 2048
    static let tilePixelHeight = 1024
    static var pixelsPerMeter: CGFloat { CGFloat(tilePixelWidth) / CGFloat(surfaceWidth) }

    static var lineHeight: CGFloat { 0.014 * pixelsPerMeter }
    static var fontSize: CGFloat { 0.0094 * pixelsPerMeter }
    static var marginFontSize: CGFloat { 0.0058 * pixelsPerMeter }
    static var leftMargin: CGFloat { 0.10 * pixelsPerMeter }
    static var rightMargin: CGFloat { 0.03 * pixelsPerMeter }
    static var topMargin: CGFloat { 0.02 * pixelsPerMeter }
    static var paragraphGap: CGFloat { lineHeight * 0.45 }
    /// Distance from the top of a line to its baseline.
    static var baselineOffset: CGFloat { lineHeight * 0.72 }

    let chapter: Int
    let words: [PageWord]
    /// Top of each line in pixels.
    let lineTops: [CGFloat]
    let unitLabels: [PageUnitLabel]
    let contentHeight: CGFloat

    var tileCount: Int {
        max(1, Int((contentHeight / CGFloat(Self.tilePixelHeight)).rounded(.up)))
    }

    static func bodyFont() -> CTFont {
        CTFontCreateUIFontForLanguage(.system, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
    }

    static func marginFont() -> CTFont {
        CTFontCreateUIFontForLanguage(.system, marginFontSize, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, marginFontSize, nil)
    }

    static func line(_ text: String, font: CTFont, color: CGColor) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    init(chapter: Chapter) {
        let font = Self.bodyFont()
        var widthCache: [String: CGFloat] = [:]
        func measure(_ text: String?) -> CGFloat {
            guard let text, !text.isEmpty else { return 0 }
            if let cached = widthCache[text] { return cached }
            let width = CGFloat(CTLineGetTypographicBounds(Self.line(text, font: font, color: Palette.kept), nil, nil, nil))
            widthCache[text] = width
            return width
        }

        let space = measure(" ")
        let textLeft = Self.leftMargin
        let textRight = CGFloat(Self.tilePixelWidth) - Self.rightMargin

        var words: [PageWord] = []
        var lineTops: [CGFloat] = [Self.topMargin]
        var labels: [PageUnitLabel] = []
        var x = textLeft
        var lineHasWords = false

        func newLine(extra: CGFloat = 0) {
            lineTops.append(lineTops[lineTops.count - 1] + Self.lineHeight + extra)
            x = textLeft
            lineHasWords = false
        }

        // Paragraphs follow the web page: a new paragraph starts at each vulgate unit; dropped
        // words stay in the current paragraph unless their unit exists only in the Nepalese.
        let laterUnits = Set(chapter.items.filter { $0.change != .dropped }.map(\.unit))
        var currentUnit = -1
        var currentEarlierOnly = false

        for (index, item) in chapter.items.enumerated() {
            let isDropped = item.change == .dropped
            var unit = item.unit
            if isDropped && laterUnits.contains(unit) && currentUnit >= 0 && !currentEarlierOnly {
                unit = currentUnit
            }
            let earlierOnly = isDropped && !laterUnits.contains(item.unit)
            if unit != currentUnit && (!isDropped || earlierOnly || currentUnit < 0) {
                if lineHasWords || currentUnit >= 0 { newLine(extra: Self.paragraphGap) }
                currentUnit = unit
                currentEarlierOnly = earlierOnly
                labels.append(PageUnitLabel(unit: unit, line: lineTops.count - 1, earlierOnly: earlierOnly))
            }

            let slot = max(measure(item.earlier), measure(item.later), space)
            if lineHasWords && x + slot > textRight { newLine() }
            words.append(PageWord(item: index, line: lineTops.count - 1, x: x, slotWidth: slot))
            x += slot + space
            lineHasWords = true
        }

        self.chapter = chapter.id
        self.words = words
        self.lineTops = lineTops
        self.unitLabels = labels
        self.contentHeight = (lineTops.last ?? 0) + Self.lineHeight + Self.topMargin
    }

    /// Lines whose band overlaps the given pixel range.
    func lines(overlapping range: ClosedRange<CGFloat>) -> Range<Int> {
        let first = lineTops.partitionIndex { $0 + Self.lineHeight >= range.lowerBound }
        let end = lineTops.partitionIndex { $0 > range.upperBound }
        return first..<max(first, end)
    }

    /// Words on the given lines, in order.
    func words(onLines lines: Range<Int>) -> ArraySlice<PageWord> {
        guard !lines.isEmpty else { return [] }
        let first = words.partitionIndex { $0.line >= lines.lowerBound }
        let end = words.partitionIndex { $0.line >= lines.upperBound }
        return words[first..<end]
    }

    /// The word whose slot contains a point in content pixels, if any.
    func word(at point: CGPoint) -> PageWord? {
        let lineIndex = lineTops.partitionIndex { $0 > point.y } - 1
        guard lineIndex >= 0, point.y <= lineTops[lineIndex] + Self.lineHeight else { return nil }
        let space = Self.fontSize * 0.25
        return words(onLines: lineIndex..<(lineIndex + 1)).first {
            point.x >= $0.x - space && point.x <= $0.x + $0.slotWidth + space
        }
    }
}

extension RandomAccessCollection {
    /// Index of the first element for which `predicate` is true, assuming the collection is
    /// partitioned (all false, then all true).
    nonisolated func partitionIndex(where predicate: (Element) -> Bool) -> Index {
        var low = startIndex
        var count = self.count
        while count > 0 {
            let half = count / 2
            let mid = index(low, offsetBy: half)
            if predicate(self[mid]) {
                count = half
            } else {
                low = index(after: mid)
                count -= half + 1
            }
        }
        return low
    }
}
