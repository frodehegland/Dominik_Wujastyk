import Foundation
import Observation

/// A word picked on the Page.
nonisolated struct WordSelection: Sendable, Equatable {
    let chapter: Int
    let item: Int
    /// Point on the page surface (page-local metres) where the card should appear.
    let anchor: SIMD3<Float>
}

nonisolated enum ChapterSort: String, CaseIterable, Identifiable, Sendable {
    case textOrder = "Text order"
    case mostAdded = "Most added"
    case mostDropped = "Most dropped"
    case mostStable = "Most stable"

    var id: String { rawValue }
}

/// All app state shared by the control panel and the immersive scene.
@Observable
final class TracesState {
    // Data
    private(set) var data: TracesData?
    private(set) var wallLayout: WallLayout?
    private(set) var selfTest: SelfTestReport?
    private(set) var loadError: String?

    // Time, 0 = 878 (Nepalese) … 1 = 1938 (vulgate). Changes opacity only.
    var t: Float = 0.5
    private(set) var isPlaying = false

    // Depth spread D for each surface, in metres.
    var wallSpread: Float = DepthModel.wallDefaultSpread
    var pageSpread: Float = DepthModel.pageDefaultSpread
    /// True while a slider or gesture is changing D continuously (skips the animation).
    var isAdjustingSpread = false

    var visibleChanges: Set<Change> = Set(Change.allCases)

    var selectedChapter: Int? {
        didSet { if selectedChapter != oldValue { selectedWord = nil } }
    }
    var selectedWord: WordSelection?
    var chapterSort: ChapterSort = .textOrder

    var isImmersiveSpaceOpen = false

    private var playTask: Task<Void, Never>?

    /// Spread of whichever surface is active: the Page when a chapter is open, otherwise the Wall.
    var activeSpread: Float {
        get { selectedChapter == nil ? wallSpread : pageSpread }
        set {
            let clamped = min(max(newValue, 0), DepthModel.maxSpread)
            if selectedChapter == nil { wallSpread = clamped } else { pageSpread = clamped }
        }
    }

    func isVisible(_ layer: Layer) -> Bool {
        visibleChanges.contains(layer.change)
    }

    func setVisible(_ change: Change, _ visible: Bool) {
        if visible { visibleChanges.insert(change) } else { visibleChanges.remove(change) }
    }

    // MARK: Loading

    func load() async {
        guard data == nil, loadError == nil else { return }
        do {
            let (data, layout, report) = try await Task.detached(priority: .userInitiated) {
                let data = try TracesData.loadBundled()
                let report = data.selfTest()
                let layout = WallLayout(data: data)
                return (data, layout, report)
            }.value
            self.data = data
            self.wallLayout = layout
            self.selfTest = report
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Chapters

    var sortedChapters: [Chapter] {
        guard let chapters = data?.chapters else { return [] }
        switch chapterSort {
        case .textOrder: return chapters
        case .mostAdded: return chapters.sorted { $0.counts.added > $1.counts.added }
        case .mostDropped: return chapters.sorted { $0.counts.dropped > $1.counts.dropped }
        case .mostStable: return chapters.sorted { $0.stability > $1.stability }
        }
    }

    func openChapter(_ id: Int) {
        guard let count = data?.chapters.count, (0..<count).contains(id) else { return }
        selectedChapter = id
    }

    func closeChapter() {
        selectedChapter = nil
    }

    func stepChapter(by offset: Int) {
        guard let count = data?.chapters.count, count > 0 else { return }
        let current = selectedChapter ?? (offset > 0 ? -1 : count)
        openChapter(min(max(current + offset, 0), count - 1))
    }

    // MARK: Time

    func setPreset(_ value: Float) {
        stopPlaying()
        t = value
    }

    func togglePlay(reduceMotion: Bool) {
        if isPlaying {
            stopPlaying()
        } else {
            play(reduceMotion: reduceMotion)
        }
    }

    func stopPlaying() {
        playTask?.cancel()
        playTask = nil
        isPlaying = false
    }

    /// Animates `t` from 0 to 1 over 8 seconds, or steps through the presets with Reduce Motion.
    private func play(reduceMotion: Bool) {
        isPlaying = true
        if t >= 1 { t = 0 }
        playTask = Task { [weak self] in
            let duration: Float = 8
            if reduceMotion {
                for preset: Float in [0, 0.5, 1] where preset >= (self?.t ?? 0) {
                    self?.t = preset
                    try? await Task.sleep(for: .seconds(Double(duration) / 3))
                    if Task.isCancelled { return }
                }
            } else {
                let clock = ContinuousClock()
                var last = clock.now
                while !Task.isCancelled, let self, self.t < 1 {
                    try? await Task.sleep(for: .milliseconds(16))
                    let now = clock.now
                    let elapsed = now - last
                    last = now
                    let seconds = Float(elapsed.components.seconds) + Float(elapsed.components.attoseconds) / 1e18
                    self.t = min(1, self.t + seconds / duration)
                }
            }
            if !Task.isCancelled { self?.isPlaying = false }
        }
    }
}
