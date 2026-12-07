import Foundation

/// A stroke rectangle in panel-local metres: `x` is the left edge, `y` the top edge.
nonisolated struct StrokeRect: Sendable {
    var x: Float
    var y: Float
    var width: Float
}

/// The rows one paragraph occupies on its panel, in panel-local metres.
nonisolated struct ParagraphBand: Sendable {
    let paragraph: Int
    let top: Float
    let bottom: Float
}

/// The area a book occupies on its panel, in panel-local metres.
nonisolated struct BookBlock: Sendable {
    let book: Int
    let top: Float
    let bottom: Float
    let left: Float
    let right: Float
    let paragraphs: [ParagraphBand]

    var width: Float { right - left }
    var height: Float { top - bottom }
    var centre: SIMD2<Float> { [(left + right) / 2, (top + bottom) / 2] }

    /// The paragraph drawn at panel-local height `y`, or the nearest one.
    func paragraph(atY y: Float) -> Int? {
        paragraphs.first { y <= $0.top && y > $0.bottom }?.paragraph
            ?? paragraphs.min { abs(($0.top + $0.bottom) / 2 - y) < abs(($1.top + $1.bottom) / 2 - y) }?.paragraph
    }
}

nonisolated struct StoryWallPanel: Sendable {
    let part: Int
    let name: String
    let width: Float
    let height: Float
    /// Angle of the panel centre around the viewer, radians; 0 is straight ahead.
    let angle: Float
    let letterUnit: Float
    let strokeHeight: Float
    /// Strokes per era, indexed by `Era.index`.
    let strokes: [[StrokeRect]]
    /// Hairlines on the text plane under every word that stands off it.
    let ghosts: [StrokeRect]
    let ghostHeight: Float
    let blocks: [BookBlock]
}

/// Overview of the whole poem: one panel per movement on an arc around the viewer.
nonisolated struct StoryWallLayout: Sendable {
    static let radius: Float = 2.2
    static let arcDegrees: Float = 150
    static let panelHeight: Float = 1.4
    static let centreHeight: Float = 1.35
    static let panelGap: Float = 0.08

    static let rowPitchLetters: Float = 3.2
    static let strokeLetters: Float = 2.0
    static let wordGapLetters: Float = 1.0
    static let bookGapLetters: Float = 4.0
    static let ghostLetters: Float = 0.3

    let panels: [StoryWallPanel]

    init(data: StoryData) {
        let wordCounts = data.parts.map { part in part.books.reduce(0) { $0 + data.books[$1].words.count } }
        let total = Float(max(wordCounts.reduce(0, +), 1))
        let arc = Self.arcDegrees * .pi / 180
        let available = Self.radius * arc - Self.panelGap * Float(max(data.parts.count - 1, 0))

        var panels: [StoryWallPanel] = []
        var cursor = -arc / 2
        for (index, part) in data.parts.enumerated() {
            let width = available * Float(wordCounts[index]) / total
            let angle = cursor + width / 2 / Self.radius
            cursor += (width + Self.panelGap) / Self.radius
            let books = part.books.map { data.books[$0] }
            panels.append(Self.layoutPanel(part: part, books: books, eraCount: data.eras.count,
                                           width: width, angle: angle))
        }
        self.panels = panels
    }

    private static func layoutPanel(part: StoryPart, books: [Book], eraCount: Int,
                                    width: Float, angle: Float) -> StoryWallPanel {
        let height = panelHeight
        let unit = fitLetterUnit(books: books, width: width, height: height)
        let strokeHeight = unit * strokeLetters
        let ghostHeight = unit * ghostLetters

        var strokes = Array(repeating: [StrokeRect](), count: eraCount)
        var ghosts: [StrokeRect] = []
        var blocks: [BookBlock] = []
        var bands: [ParagraphBand] = []
        let left = -width / 2
        let top = height / 2

        flow(books: books, width: width, unit: unit) { word, x, y in
            let rect = StrokeRect(x: left + x, y: top - y,
                                  width: Float(max(StoryDepth.letters(word.text), 1)) * unit)
            strokes[word.era].append(rect)
            if word.era != StoryData.presentIndex {
                ghosts.append(StrokeRect(x: rect.x, y: rect.y - strokeHeight - ghostHeight, width: rect.width))
            }
        } paragraphEnded: { paragraph, startY, endY in
            bands.append(ParagraphBand(paragraph: paragraph, top: top - startY, bottom: top - endY))
        } bookEnded: { book, startY, endY in
            blocks.append(BookBlock(book: book.id, top: top - startY, bottom: top - endY,
                                    left: left, right: -left, paragraphs: bands))
            bands = []
        }

        return StoryWallPanel(part: part.id, name: part.name, width: width, height: height, angle: angle,
                              letterUnit: unit, strokeHeight: strokeHeight, strokes: strokes,
                              ghosts: ghosts, ghostHeight: ghostHeight, blocks: blocks)
    }

    /// Largest letter unit for which the part's strokes fit the panel.
    private static func fitLetterUnit(books: [Book], width: Float, height: Float) -> Float {
        var low: Float = 0.000_01
        var high: Float = 0.05
        for _ in 0..<32 {
            let mid = (low + high) / 2
            if flow(books: books, width: width, unit: mid) <= height { low = mid } else { high = mid }
        }
        return low
    }

    /// Flows words left to right in rows, paragraphs on new rows, books top to bottom.
    /// Returns the height used; `x`, `y` are from the panel's top-left, y downwards.
    @discardableResult
    private static func flow(books: [Book], width: Float, unit: Float,
                             place: ((StoryWord, Float, Float) -> Void)? = nil,
                             paragraphEnded: ((Int, Float, Float) -> Void)? = nil,
                             bookEnded: ((Book, Float, Float) -> Void)? = nil) -> Float {
        let pitch = unit * rowPitchLetters
        let gap = unit * wordGapLetters
        var y: Float = 0
        for (index, book) in books.enumerated() {
            if index > 0 { y += unit * bookGapLetters }
            let startY = y
            for (paragraphIndex, paragraph) in book.paragraphs.enumerated() {
                let paragraphY = y
                var x: Float = 0
                for word in book.words[paragraph.words] {
                    let w = Float(max(StoryDepth.letters(word.text), 1)) * unit
                    if x > 0 && x + w > width {
                        x = 0
                        y += pitch
                    }
                    place?(word, x, y)
                    x += w + gap
                }
                y += pitch
                paragraphEnded?(paragraphIndex, paragraphY, y)
            }
            bookEnded?(book, startY, y)
        }
        return y
    }
}
