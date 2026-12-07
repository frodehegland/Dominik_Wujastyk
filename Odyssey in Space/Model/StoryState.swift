import Foundation
import Observation

/// A word picked on the Page.
nonisolated struct WordSelection: Sendable, Equatable {
    let book: Int
    let word: Int
}

/// A paragraph picked on the Wall, with where on its panel it was picked.
nonisolated struct PassageSelection: Sendable, Equatable {
    let book: Int
    let paragraph: Int
    let part: Int
    /// Panel-local metres.
    let point: SIMD2<Float>
}

/// The three-way switch per era in the control panel.
nonisolated enum EraVisibility: String, CaseIterable, Identifiable, Sendable {
    case shown = "Show"
    case hidden = "Hide"
    case only = "Only"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .shown: "eye"
        case .hidden: "eye.slash"
        case .only: "scope"
        }
    }
}

nonisolated enum BookSort: String, CaseIterable, Identifiable, Sendable {
    case readingOrder = "Reading order"
    case mostElsewhere = "Most told outside the present"
    case mostPresent = "Most in the present"

    var id: String { rawValue }
}

/// All app state shared by the control panel and the immersive scene.
@Observable
final class StoryState {
    // Data
    private(set) var data: StoryData?
    private(set) var wallLayout: StoryWallLayout?
    private(set) var loadError: String?

    /// Story time in focus, in era positions; nil shows every era at full strength.
    var focus: Float?
    private(set) var isPlaying = false

    var wallSpread: Float = StoryDepth.wallDefaultSpread
    var pageSpread: Float = StoryDepth.pageDefaultSpread
    /// True while a slider or gesture changes the spread continuously (skips the animation).
    var isAdjustingSpread = false

    /// Show, hide or solo per era index; eras not listed are shown.
    var eraVisibility: [Int: EraVisibility] = [:]

    var selectedBook: Int? {
        didSet {
            if selectedBook != oldValue {
                selectedWord = nil
                selectedPassage = nil
            }
        }
    }
    /// A paragraph picked on the Wall, shown as a card with its text.
    var selectedPassage: PassageSelection?
    /// The paragraph the Page should scroll to when it next opens.
    var pendingParagraph: Int?
    var selectedWord: WordSelection?
    var bookSort: BookSort = .readingOrder

    var isImmersiveSpaceOpen = false

    private var playTask: Task<Void, Never>?

    var activeSpread: Float {
        get { selectedBook == nil ? wallSpread : pageSpread }
        set {
            let clamped = min(max(newValue, 0), StoryDepth.maxSpread)
            if selectedBook == nil { wallSpread = clamped } else { pageSpread = clamped }
        }
    }

    /// The range of story time, from the earliest era to the latest.
    var focusRange: ClosedRange<Float> {
        guard let eras = data?.eras, let first = eras.map(\.position).min(),
              let last = eras.map(\.position).max(), first < last else { return -1...0 }
        return first...last
    }

    /// With any era set to Only, just those eras show; otherwise every era not hidden.
    func isVisible(_ era: Int) -> Bool {
        let mode = visibility(of: era)
        return eraVisibility.values.contains(.only) ? mode == .only : mode != .hidden
    }

    func visibility(of era: Int) -> EraVisibility {
        eraVisibility[era] ?? .shown
    }

    func setVisibility(_ mode: EraVisibility, of era: Int) {
        eraVisibility[era] = mode == .shown ? nil : mode
    }

    func showAllEras() {
        eraVisibility = [:]
    }

    // MARK: Loading

    func load() async {
        guard data == nil, loadError == nil else { return }
        do {
            let (data, layout) = try await Task.detached(priority: .userInitiated) {
                let data = try StoryData.loadBundled()
                return (data, StoryWallLayout(data: data))
            }.value
            self.data = data
            self.wallLayout = layout
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Books

    var sortedBooks: [Book] {
        guard let books = data?.books else { return [] }
        switch bookSort {
        case .readingOrder: return books
        case .mostElsewhere: return books.sorted { $0.elsewhereShare > $1.elsewhereShare }
        case .mostPresent: return books.sorted { $0.elsewhereShare < $1.elsewhereShare }
        }
    }

    func openBook(_ id: Int) {
        guard let count = data?.books.count, (0..<count).contains(id) else { return }
        pendingParagraph = nil
        selectedBook = id
    }

    /// Opens a book on the Page, scrolled to one paragraph.
    func openBook(_ id: Int, atParagraph paragraph: Int) {
        openBook(id)
        pendingParagraph = paragraph
    }

    func closeBook() {
        selectedBook = nil
    }

    func stepBook(by offset: Int) {
        guard let count = data?.books.count, count > 0 else { return }
        let current = selectedBook ?? (offset > 0 ? -1 : count)
        openBook(min(max(current + offset, 0), count - 1))
    }

    // MARK: Story time

    func focus(on era: Era?) {
        stopPlaying()
        focus = era?.position
    }

    func togglePlay(reduceMotion: Bool) {
        if isPlaying { stopPlaying() } else { play(reduceMotion: reduceMotion) }
    }

    func stopPlaying() {
        playTask?.cancel()
        playTask = nil
        isPlaying = false
    }

    /// Sweeps the focus from the earliest story time to the latest over 12 seconds,
    /// or steps era by era with Reduce Motion.
    private func play(reduceMotion: Bool) {
        let range = focusRange
        isPlaying = true
        if focus == nil || (focus ?? 0) >= range.upperBound { focus = range.lowerBound }
        playTask = Task { [weak self] in
            let duration: Float = 12
            if reduceMotion {
                let positions = (self?.data?.eras.map(\.position) ?? []).sorted()
                for position in positions where position >= (self?.focus ?? range.lowerBound) {
                    self?.focus = position
                    try? await Task.sleep(for: .seconds(1.5))
                    if Task.isCancelled { return }
                }
            } else {
                let clock = ContinuousClock()
                var last = clock.now
                let span = range.upperBound - range.lowerBound
                while !Task.isCancelled, let self, let focus = self.focus, focus < range.upperBound {
                    try? await Task.sleep(for: .milliseconds(16))
                    let now = clock.now
                    let elapsed = now - last
                    last = now
                    let seconds = Float(elapsed.components.seconds) + Float(elapsed.components.attoseconds) / 1e18
                    self.focus = min(range.upperBound, focus + span * seconds / duration)
                }
            }
            if !Task.isCancelled { self?.isPlaying = false }
        }
    }
}
