import Foundation
import OSLog

// MARK: - Generic version-history model
//
// Nothing in this section knows about the Suśrutasaṃhitā; any text that exists in
// several states and has been aligned word by word can be described with it.

/// One state of the text, e.g. the Nepalese manuscript (878) or the vulgate (1938).
nonisolated struct TextState: Sendable, Hashable {
    let id: Int
    let label: String
    let year: Int
}

/// What happened to a word between the earliest and the latest state.
nonisolated enum Change: UInt8, Sendable, CaseIterable, Hashable {
    case kept, altered, added, dropped

    var label: String {
        switch self {
        case .kept: "Kept"
        case .altered: "Altered"
        case .added: "Added"
        case .dropped: "Dropped"
        }
    }
}

nonisolated struct WordItem: Sendable {
    let change: Change
    /// Form in the latest state (vulgate); nil if the word was dropped.
    let later: String?
    /// Form in the earliest state (Nepalese); nil if the word was added.
    let earlier: String?
    /// Index into the chapter's `unitIDs`.
    let unit: Int
    /// Index of the first state containing the word.
    let born: Int
    /// Index of the first state lacking the word, nil if it survives.
    let died: Int?
}

nonisolated struct ChangeCounts: Sendable, Equatable {
    var kept = 0
    var altered = 0
    var added = 0
    var dropped = 0

    var earlierWords: Int { kept + altered + dropped }
    var laterWords: Int { kept + altered + added }
    var total: Int { kept + altered + added + dropped }

    mutating func count(_ change: Change) {
        switch change {
        case .kept: kept += 1
        case .altered: altered += 1
        case .added: added += 1
        case .dropped: dropped += 1
        }
    }

    static func + (lhs: ChangeCounts, rhs: ChangeCounts) -> ChangeCounts {
        ChangeCounts(kept: lhs.kept + rhs.kept, altered: lhs.altered + rhs.altered,
                     added: lhs.added + rhs.added, dropped: lhs.dropped + rhs.dropped)
    }
}

nonisolated struct Chapter: Sendable, Identifiable {
    /// Position of the chapter in text order (0-based).
    let id: Int
    let section: Int
    let number: Int
    let title: String
    let unitIDs: [String]
    let items: [WordItem]
    let counts: ChangeCounts
    /// Word counts as declared in the source file (may differ from `counts`).
    let declaredEarlierWords: Int
    let declaredLaterWords: Int

    /// Share of the chapter that is unchanged, used for "most stable" sorting.
    var stability: Double {
        counts.total == 0 ? 1 : Double(counts.kept) / Double(counts.total)
    }
}

nonisolated struct TextSection: Sendable, Identifiable {
    let id: Int
    let name: String
}

nonisolated struct TracesData: Sendable {
    let states: [TextState]
    let sections: [TextSection]
    let chapters: [Chapter]
    let totals: ChangeCounts

    func sectionName(_ id: Int) -> String {
        sections.first { $0.id == id }?.name ?? "Section \(id)"
    }

    func chapterLabel(_ chapter: Chapter) -> String {
        "\(sectionName(chapter.section)) \(chapter.number)"
    }
}

// MARK: - Loading traces.json

nonisolated enum TracesLoadError: LocalizedError {
    case missingResource
    case unknownCode(String)

    var errorDescription: String? {
        switch self {
        case .missingResource: "traces.json is missing from the app bundle."
        case .unknownCode(let code): "Unknown item code “\(code)” in traces.json."
        }
    }
}

/// The on-disk shape of traces.json, as written by the Suśruta Project's `build/align.py`.
private nonisolated struct RawFile: Decodable {
    let sthanas: [String: String]
    let chapters: [RawChapter]
}

private nonisolated struct RawChapter: Decodable {
    let s: Int
    let a: Int
    let t: String?
    let units: [String]
    let neWords: Int
    let vWords: Int
    let items: [RawItem]
}

/// `[code, vulgateForm, nepaleseForm, unitIndex]`.
///
/// `align.py` writes the integer `1` as the Nepalese form of a kept item when it is
/// identical to the vulgate form, and the Nepalese spelling otherwise.
private nonisolated struct RawItem: Decodable {
    let code: String
    let vulgate: String
    /// nil when the file says "same as vulgate" (`1`).
    let nepalese: String?
    let unit: Int

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        code = try container.decode(String.self)
        vulgate = try container.decode(String.self)
        if let form = try? container.decode(String.self) {
            nepalese = form
        } else {
            _ = try container.decode(Int.self)
            nepalese = nil
        }
        unit = try container.decode(Int.self)
    }
}

extension TracesData {
    nonisolated static let logger = Logger(subsystem: "TracesInSpace", category: "TracesData")

    /// The two states of the Suśrutasaṃhitā compared by the source page.
    nonisolated static let sushrutaStates = [
        TextState(id: 0, label: "Nepalese", year: 878),
        TextState(id: 1, label: "Vulgate", year: 1938),
    ]

    nonisolated static func loadBundled() throws -> TracesData {
        guard let url = Bundle.main.url(forResource: "traces", withExtension: "json") else {
            throw TracesLoadError.missingResource
        }
        return try load(from: Data(contentsOf: url))
    }

    nonisolated static func load(from data: Data) throws -> TracesData {
        let raw = try JSONDecoder().decode(RawFile.self, from: data)

        let sections = raw.sthanas
            .compactMap { key, name in Int(key).map { TextSection(id: $0, name: name) } }
            .sorted { $0.id < $1.id }

        var totals = ChangeCounts()
        var chapters: [Chapter] = []
        chapters.reserveCapacity(raw.chapters.count)

        for (index, rawChapter) in raw.chapters.enumerated() {
            var counts = ChangeCounts()
            var items: [WordItem] = []
            items.reserveCapacity(rawChapter.items.count)
            for rawItem in rawChapter.items {
                let item = try wordItem(from: rawItem)
                counts.count(item.change)
                items.append(item)
            }
            totals = totals + counts
            chapters.append(Chapter(id: index, section: rawChapter.s, number: rawChapter.a,
                                    title: rawChapter.t ?? "", unitIDs: rawChapter.units,
                                    items: items, counts: counts,
                                    declaredEarlierWords: rawChapter.neWords,
                                    declaredLaterWords: rawChapter.vWords))
        }
        return TracesData(states: sushrutaStates, sections: sections, chapters: chapters, totals: totals)
    }

    private nonisolated static func wordItem(from raw: RawItem) throws -> WordItem {
        let vulgate = raw.vulgate.isEmpty ? nil : raw.vulgate
        let nepalese = raw.nepalese.flatMap { $0.isEmpty ? nil : $0 }
        switch raw.code {
        case "k":
            return WordItem(change: .kept, later: vulgate, earlier: nepalese ?? vulgate,
                            unit: raw.unit, born: 0, died: nil)
        case "c":
            return WordItem(change: .altered, later: vulgate, earlier: nepalese,
                            unit: raw.unit, born: 0, died: nil)
        case "a":
            return WordItem(change: .added, later: vulgate, earlier: nil,
                            unit: raw.unit, born: 1, died: nil)
        case "d":
            return WordItem(change: .dropped, later: nil, earlier: nepalese,
                            unit: raw.unit, born: 0, died: 1)
        default:
            throw TracesLoadError.unknownCode(raw.code)
        }
    }
}

// MARK: - Self-test against the build README (2026-11-30)

nonisolated struct SelfTestReport: Sendable {
    let passed: Bool
    let lines: [String]
}

extension TracesData {
    nonisolated func selfTest() -> SelfTestReport {
        let checks: [(String, Int, Int)] = [
            ("Chapters (adhyāyas)", 186, chapters.count),
            ("k items", 55_163, totals.kept),
            ("c items", 13_570, totals.altered),
            ("a items", 36_205, totals.added),
            ("d items", 20_820, totals.dropped),
            ("NE words (k + c + d)", 89_553, totals.earlierWords),
            ("V words (k + c + a)", 104_938, totals.laterWords),
            ("All items", 125_758, totals.total),
        ]
        var lines: [String] = []
        var passed = true
        for (name, expected, actual) in checks {
            if expected == actual {
                lines.append("✓ \(name): \(actual)")
            } else {
                passed = false
                lines.append("✗ \(name): expected \(expected), found \(actual)")
            }
        }

        // Informational: the per-chapter neWords / vWords fields are counted by align.py
        // before alignment and need not equal the item totals.
        let declaredNE = chapters.reduce(0) { $0 + $1.declaredEarlierWords }
        let declaredV = chapters.reduce(0) { $0 + $1.declaredLaterWords }
        if declaredNE != totals.earlierWords {
            lines.append("ℹ︎ Sum of chapter neWords fields is \(declaredNE), not \(totals.earlierWords)")
        }
        if declaredV != totals.laterWords {
            lines.append("ℹ︎ Sum of chapter vWords fields is \(declaredV), not \(totals.laterWords)")
        }

        for line in lines {
            if line.hasPrefix("✗") {
                Self.logger.error("Self-test: \(line, privacy: .public)")
            } else {
                Self.logger.info("Self-test: \(line, privacy: .public)")
            }
        }
        return SelfTestReport(passed: passed, lines: lines)
    }
}
