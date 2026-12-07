import CoreGraphics
import CoreText
import Foundation

/// Where one word sits on the Page, in texture pixels from the top-left of the book.
nonisolated struct PageWord: Sendable {
    let word: Int
    let line: Int
    let x: CGFloat
    let width: CGFloat
}

/// A paragraph address drawn in the left margin, e.g. "8C".
nonisolated struct PageMarginLabel: Sendable {
    let paragraph: Int
    let line: Int
}

/// Typesets one book once; renderers and hit testing work from the recorded rects.
nonisolated struct StoryPageLayout: Sendable {
    static let surfaceWidth: Float = 0.9
    static let tileHeight: Float = 0.45
    static let viewportHeight: Float = 0.8

    // 2048 × 1024 per tile and era layer (about 2,300 px per metre).
    static let tilePixelWidth = 2048
    static let tilePixelHeight = 1024
    static var pixelsPerMeter: CGFloat { CGFloat(tilePixelWidth) / CGFloat(surfaceWidth) }

    static var lineHeight: CGFloat { 0.014 * pixelsPerMeter }
    static var fontSize: CGFloat { 0.0094 * pixelsPerMeter }
    static var marginFontSize: CGFloat { 0.0058 * pixelsPerMeter }
    static var leftMargin: CGFloat { 0.08 * pixelsPerMeter }
    static var rightMargin: CGFloat { 0.03 * pixelsPerMeter }
    static var topMargin: CGFloat { 0.02 * pixelsPerMeter }
    static var paragraphGap: CGFloat { lineHeight * 0.5 }
    static var baselineOffset: CGFloat { lineHeight * 0.72 }

    let book: Int
    let words: [PageWord]
    let lineTops: [CGFloat]
    let marginLabels: [PageMarginLabel]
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

    init(book: Book) {
        let font = Self.bodyFont()
        var widthCache: [String: CGFloat] = [:]
        func measure(_ text: String) -> CGFloat {
            if let cached = widthCache[text] { return cached }
            let width = CGFloat(CTLineGetTypographicBounds(Self.line(text, font: font, color: StoryPalette.muted), nil, nil, nil))
            widthCache[text] = width
            return width
        }

        let space = measure(" ")
        let textLeft = Self.leftMargin
        let textRight = CGFloat(Self.tilePixelWidth) - Self.rightMargin

        var words: [PageWord] = []
        var lineTops: [CGFloat] = [Self.topMargin]
        var labels: [PageMarginLabel] = []

        for (paragraphIndex, paragraph) in book.paragraphs.enumerated() {
            if paragraphIndex > 0 {
                lineTops.append(lineTops[lineTops.count - 1] + Self.lineHeight + Self.paragraphGap)
            }
            labels.append(PageMarginLabel(paragraph: paragraphIndex, line: lineTops.count - 1))
            var x = textLeft
            var lineHasWords = false
            for index in paragraph.words {
                let width = measure(book.words[index].text)
                if lineHasWords && x + width > textRight {
                    lineTops.append(lineTops[lineTops.count - 1] + Self.lineHeight)
                    x = textLeft
                }
                words.append(PageWord(word: index, line: lineTops.count - 1, x: x, width: width))
                x += width + space
                lineHasWords = true
            }
        }

        self.book = book.id
        self.words = words
        self.lineTops = lineTops
        self.marginLabels = labels
        self.contentHeight = (lineTops.last ?? 0) + Self.lineHeight + Self.topMargin
    }

    func lines(overlapping range: ClosedRange<CGFloat>) -> Range<Int> {
        let first = lineTops.partitionIndex { $0 + Self.lineHeight >= range.lowerBound }
        let end = lineTops.partitionIndex { $0 > range.upperBound }
        return first..<max(first, end)
    }

    func words(onLines lines: Range<Int>) -> ArraySlice<PageWord> {
        guard !lines.isEmpty else { return [] }
        let first = words.partitionIndex { $0.line >= lines.lowerBound }
        let end = words.partitionIndex { $0.line >= lines.upperBound }
        return words[first..<end]
    }

    func word(at point: CGPoint) -> PageWord? {
        let lineIndex = lineTops.partitionIndex { $0 > point.y } - 1
        guard lineIndex >= 0, point.y <= lineTops[lineIndex] + Self.lineHeight else { return nil }
        let slack = Self.fontSize * 0.25
        return words(onLines: lineIndex..<(lineIndex + 1)).first {
            point.x >= $0.x - slack && point.x <= $0.x + $0.width + slack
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
