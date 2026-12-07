import CoreGraphics
import Foundation
import OSLog

// MARK: - Model
//
// A text in reading order, with every word assigned to an era of story time.
// Nothing here is specific to the Odyssey except the loader at the bottom.

/// A period of story time, placed along z as a fraction of the depth spread.
nonisolated struct Era: Sendable, Identifiable, Hashable {
    let id: String
    let index: Int
    let label: String
    let detail: String
    /// Negative is earlier than the present (behind the text plane), positive later.
    let position: Float
    let rgb: SIMD3<Float>

    var color: CGColor { CGColor(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1) }
}

nonisolated struct StoryWord: Sendable {
    let text: String
    let era: Int
    /// Index of the paragraph within its book.
    let paragraph: Int
}

nonisolated struct StoryParagraph: Sendable {
    let address: String
    let words: Range<Int>
}

nonisolated struct Book: Sendable, Identifiable {
    /// Position in reading order (0-based).
    let id: Int
    let number: Int
    let roman: String
    let title: String
    let argument: String
    let words: [StoryWord]
    let paragraphs: [StoryParagraph]
    /// Word counts indexed by era.
    let eraCounts: [Int]

    /// Share of the book told outside the present.
    var elsewhereShare: Double {
        words.isEmpty ? 0 : 1 - Double(eraCounts[StoryData.presentIndex]) / Double(words.count)
    }
}

/// A group of books shown as one panel on the Wall.
nonisolated struct StoryPart: Sendable, Identifiable {
    let id: Int
    let name: String
    let books: [Int]
}

/// The annotation behind a paragraph, shown on the word card.
nonisolated struct PassageNote: Sendable {
    let note: String
}

nonisolated struct StoryData: Sendable {
    static let presentIndex = 7

    let title: String
    let translator: String
    let year: Int
    let eras: [Era]
    let books: [Book]
    let parts: [StoryPart]
    let notes: [String: PassageNote]
    /// Annotation entries that could not be applied (unknown address, phrase not found).
    let issues: [String]

    var totalWords: Int { books.reduce(0) { $0 + $1.words.count } }

    func eraCounts() -> [Int] {
        books.reduce(into: Array(repeating: 0, count: eras.count)) { total, book in
            for (index, count) in book.eraCounts.enumerated() { total[index] += count }
        }
    }
}

// MARK: - Loading odyssey.json and storytime.json

nonisolated enum StoryLoadError: LocalizedError {
    case missingResource(String)
    case badEras

    var errorDescription: String? {
        switch self {
        case .missingResource(let name): "\(name) is missing from the app bundle."
        case .badEras: "storytime.json must list the eras, including “present”."
        }
    }
}

private nonisolated struct RawText: Decodable {
    struct RawBook: Decodable {
        let number: Int
        let title: String
        let roman: String
        let argument: String
        let paragraphs: [RawParagraph]
    }
    struct RawParagraph: Decodable {
        let address: String
        let text: String
    }
    let title: String
    let translator: String
    let year: Int
    let books: [RawBook]
}

private nonisolated struct RawStoryTime: Decodable {
    struct RawEra: Decodable {
        let id: String
        let label: String
        let detail: String
        let position: Float
        let color: String
    }
    struct RawPassage: Decodable {
        struct Split: Decodable {
            let at: String
            let era: String
        }
        let address: String
        let era: String
        let splits: [Split]?
        let note: String?
    }
    let eras: [RawEra]
    let defaultEra: String
    let bookDefaults: [String: String]
    let passages: [RawPassage]
}

extension StoryData {
    nonisolated static let logger = Logger(subsystem: "OdysseyInSpace", category: "StoryData")

    /// The movements of the poem, one Wall panel each. Ithaca is split in two so no panel
    /// is much wider than the others.
    nonisolated static let odysseyParts: [(String, ClosedRange<Int>)] = [
        ("Telemachy · I–IV", 1...4),
        ("Calypso and the Phaeacians · V–VIII", 5...8),
        ("The Wanderings · IX–XII", 9...12),
        ("Ithaca: the Beggar · XIII–XVIII", 13...18),
        ("Ithaca: the Bow · XIX–XXIV", 19...24),
    ]

    nonisolated static func loadBundled() throws -> StoryData {
        guard let textURL = Bundle.main.url(forResource: "odyssey", withExtension: "json") else {
            throw StoryLoadError.missingResource("odyssey.json")
        }
        guard let timeURL = Bundle.main.url(forResource: "storytime", withExtension: "json") else {
            throw StoryLoadError.missingResource("storytime.json")
        }
        return try load(text: Data(contentsOf: textURL), storyTime: Data(contentsOf: timeURL))
    }

    nonisolated static func load(text: Data, storyTime: Data) throws -> StoryData {
        let rawText = try JSONDecoder().decode(RawText.self, from: text)
        let rawTime = try JSONDecoder().decode(RawStoryTime.self, from: storyTime)

        let eras = rawTime.eras.enumerated().map { index, era in
            Era(id: era.id, index: index, label: era.label, detail: era.detail,
                position: era.position, rgb: rgb(hex: era.color))
        }
        let eraIndex = Dictionary(uniqueKeysWithValues: eras.map { ($0.id, $0.index) })
        guard let defaultEra = eraIndex[rawTime.defaultEra],
              eraIndex["present"] == presentIndex else { throw StoryLoadError.badEras }

        var issues: [String] = []
        var passages: [String: RawStoryTime.RawPassage] = [:]
        for passage in rawTime.passages { passages[passage.address] = passage }
        var used = Set<String>()

        var books: [Book] = []
        for (bookIndex, rawBook) in rawText.books.enumerated() {
            let bookDefault = rawTime.bookDefaults[String(rawBook.number)].flatMap { eraIndex[$0] } ?? defaultEra
            var words: [StoryWord] = []
            var paragraphs: [StoryParagraph] = []
            var counts = Array(repeating: 0, count: eras.count)

            for (paragraphIndex, paragraph) in rawBook.paragraphs.enumerated() {
                // Era boundaries in this paragraph, as (start of text from which it applies, era).
                var boundaries: [(String.Index, Int)] = [(paragraph.text.startIndex, bookDefault)]
                if let passage = passages[paragraph.address] {
                    used.insert(paragraph.address)
                    if let era = eraIndex[passage.era] {
                        boundaries = [(paragraph.text.startIndex, era)]
                    } else {
                        issues.append("\(paragraph.address): unknown era “\(passage.era)”")
                    }
                    var searchFrom = paragraph.text.startIndex
                    for split in passage.splits ?? [] {
                        guard let era = eraIndex[split.era] else {
                            issues.append("\(paragraph.address): unknown era “\(split.era)”")
                            continue
                        }
                        guard let range = paragraph.text.range(of: split.at, range: searchFrom..<paragraph.text.endIndex)
                                ?? paragraph.text.range(of: split.at) else {
                            issues.append("\(paragraph.address): phrase not found “\(split.at)”")
                            continue
                        }
                        boundaries.append((range.lowerBound, era))
                        searchFrom = range.lowerBound
                    }
                    boundaries.sort { $0.0 < $1.0 }
                }

                let first = words.count
                var boundary = 0
                for token in paragraph.text.split(whereSeparator: \.isWhitespace) {
                    while boundary + 1 < boundaries.count && token.startIndex >= boundaries[boundary + 1].0 {
                        boundary += 1
                    }
                    let era = boundaries[boundary].1
                    words.append(StoryWord(text: String(token), era: era, paragraph: paragraphIndex))
                    counts[era] += 1
                }
                paragraphs.append(StoryParagraph(address: paragraph.address, words: first..<words.count))
            }
            books.append(Book(id: bookIndex, number: rawBook.number, roman: rawBook.roman,
                              title: rawBook.title, argument: rawBook.argument,
                              words: words, paragraphs: paragraphs, eraCounts: counts))
        }

        for address in Set(passages.keys).subtracting(used).sorted() {
            issues.append("\(address): no paragraph with this address")
        }
        for issue in issues { logger.error("Annotation: \(issue, privacy: .public)") }

        let parts = odysseyParts.enumerated().map { index, part in
            StoryPart(id: index, name: part.0,
                      books: books.filter { part.1.contains($0.number) }.map(\.id))
        }.filter { !$0.books.isEmpty }

        let notes = passages.compactMapValues { passage in
            passage.note.map { PassageNote(note: $0) }
        }

        return StoryData(title: rawText.title, translator: rawText.translator, year: rawText.year,
                         eras: eras, books: books, parts: parts, notes: notes, issues: issues)
    }

    private nonisolated static func rgb(hex: String) -> SIMD3<Float> {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(digits, radix: 16) ?? 0xFFFFFF
        return [Float((value >> 16) & 0xFF) / 255, Float((value >> 8) & 0xFF) / 255, Float(value & 0xFF) / 255]
    }
}
