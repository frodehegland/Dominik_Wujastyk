import SwiftUI

/// The window beside the scene: time, depth, layers and the chapter table.
struct ControlPanel: View {
    @Environment(TracesState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(visionOS)
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    #endif

    var body: some View {
        NavigationSplitView {
            controls
                .navigationTitle("Traces in Space")
                .navigationSplitViewColumnWidth(min: 340, ideal: 380)
        } detail: {
            ChapterTable()
                .navigationTitle("Chapters")
        }
        .task {
            await state.load()
            #if os(visionOS)
            if state.data != nil && !state.isImmersiveSpaceOpen {
                await showWall()
            }
            #endif
        }
        #if os(visionOS)
        .onChange(of: state.selectedChapter) { _, chapter in
            // Selecting a chapter in the table needs the scene to be open.
            if chapter != nil && !state.isImmersiveSpaceOpen {
                Task { await showWall() }
            }
        }
        #endif
    }

    #if os(visionOS)
    private func showWall() async {
        if case .error = await openImmersiveSpace(id: TracesApp.immersiveSpaceID) {
            state.isImmersiveSpaceOpen = false
        }
    }
    #endif

    private var controls: some View {
        Form {
            if let error = state.loadError {
                Section { Label(error, systemImage: "exclamationmark.triangle") }
            } else if state.data == nil {
                Section { ProgressView("Loading traces.json…") }
            }

            #if os(visionOS)
            Section {
                Toggle("Show Wall", isOn: Binding(
                    get: { state.isImmersiveSpaceOpen },
                    set: { show in
                        Task {
                            if show { await showWall() } else { await dismissImmersiveSpace() }
                        }
                    }))
                .disabled(state.data == nil)
            }
            #endif

            timeSection
            depthSection
            layerSection
            chapterSection
            selfTestSection
        }
    }

    // MARK: Time

    private var timeSection: some View {
        Section("Time") {
            HStack {
                Button(state.isPlaying ? "Pause" : "Play",
                       systemImage: state.isPlaying ? "pause.fill" : "play.fill") {
                    state.togglePlay(reduceMotion: reduceMotion)
                }
                .frame(minWidth: 110, alignment: .leading)
                Spacer()
                Text(yearLabel)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Slider(value: Binding(get: { state.t }, set: { state.stopPlaying(); state.t = $0 }), in: 0...1) {
                Text("Time")
            } minimumValueLabel: {
                Text("878")
            } maximumValueLabel: {
                Text("1938")
            }
            .accessibilityValue(yearLabel)

            Picker("View", selection: Binding(
                get: { Preset(t: state.t) },
                set: { if let value = $0.value { state.setPreset(value) } })) {
                Text("Nepalese").tag(Preset.nepalese)
                Text("Both").tag(Preset.both)
                Text("Vulgate").tag(Preset.vulgate)
                if Preset(t: state.t) == .between {
                    Text("—").tag(Preset.between)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var yearLabel: String {
        "≈ \(Int((878 + (1938 - 878) * state.t).rounded())) CE"
    }

    // MARK: Depth

    private var depthSection: some View {
        Section {
            HStack {
                Slider(value: Binding(get: { state.activeSpread }, set: { state.activeSpread = $0 }),
                       in: 0...DepthModel.maxSpread) {
                    Text("Depth spread")
                } onEditingChanged: { editing in
                    state.isAdjustingSpread = editing
                }
                .accessibilityValue("\(Int((state.activeSpread * 100).rounded())) centimetres")
                Text("\(Int((state.activeSpread * 100).rounded())) cm")
                    .monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
            }
            Button("Flat", systemImage: "square.3.layers.3d.down.right.slash") {
                state.activeSpread = 0
            }
            .disabled(state.activeSpread == 0)
        } header: {
            Text("Depth spread · \(state.selectedChapter == nil ? "Wall" : "Page")")
        } footer: {
            Text("Behind the text plane: dropped and earlier forms (878). In front: added and later forms (1938).")
        }
    }

    // MARK: Layers

    private var layerSection: some View {
        Section("Layers") {
            ForEach(Change.allCases, id: \.self) { change in
                Toggle(isOn: Binding(get: { state.visibleChanges.contains(change) },
                                     set: { state.setVisible(change, $0) })) {
                    Label {
                        Text(change == .dropped ? "Dropped (keep visible)" : change.label)
                    } icon: {
                        Circle().fill(Color(cgColor: Palette.color(for: change))).frame(width: 12, height: 12)
                    }
                }
            }
        }
    }

    // MARK: Chapter

    private var chapterSection: some View {
        Section("Chapter") {
            if let id = state.selectedChapter, let data = state.data {
                let chapter = data.chapters[id]
                Text(chapter.title.isEmpty ? data.chapterLabel(chapter) : "\(data.chapterLabel(chapter)) · \(chapter.title)")
                    .font(.headline)
            } else {
                Text("Wall: the whole text").foregroundStyle(.secondary)
            }
            HStack {
                Button("Previous", systemImage: "chevron.left") { state.stepChapter(by: -1) }
                Spacer()
                if state.selectedChapter != nil {
                    Button("Close", systemImage: "xmark") { state.closeChapter() }
                    Spacer()
                }
                Button("Next", systemImage: "chevron.right") { state.stepChapter(by: 1) }
            }
            .buttonStyle(.borderless)
            .disabled(state.data == nil)
        }
    }

    // MARK: Self-test

    @ViewBuilder
    private var selfTestSection: some View {
        if let report = state.selfTest {
            Section {
                DisclosureGroup {
                    ForEach(report.lines, id: \.self) { line in
                        Text(line).font(.caption.monospaced())
                    }
                } label: {
                    Label(report.passed ? "Loader totals match the build README" : "Loader totals differ",
                          systemImage: report.passed ? "checkmark.seal" : "exclamationmark.triangle")
                }
            }
        }
    }
}

/// The web page's Nepalese / Both / Vulgate switch as positions of `t`.
private enum Preset: Hashable {
    case nepalese, both, vulgate, between

    init(t: Float) {
        switch t {
        case 0: self = .nepalese
        case 0.5: self = .both
        case 1: self = .vulgate
        default: self = .between
        }
    }

    var value: Float? {
        switch self {
        case .nepalese: 0
        case .both: 0.5
        case .vulgate: 1
        case .between: nil
        }
    }
}

/// Chapter table: name, NE words, V words, added, dropped; sortable; selecting a row opens it.
struct ChapterTable: View {
    @Environment(TracesState.self) private var state

    var body: some View {
        @Bindable var state = state
        List {
            Section {
                ForEach(state.sortedChapters) { chapter in
                    Button {
                        state.openChapter(chapter.id)
                    } label: {
                        ChapterRow(chapter: chapter,
                                   label: state.data?.chapterLabel(chapter) ?? "",
                                   isSelected: chapter.id == state.selectedChapter)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                ChapterRow.header
            }
        }
        .toolbar {
            Picker("Sort", selection: $state.chapterSort) {
                ForEach(ChapterSort.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
        }
    }
}

private struct ChapterRow: View {
    let chapter: Chapter
    let label: String
    let isSelected: Bool

    var body: some View {
        let c = chapter.counts
        HStack {
            VStack(alignment: .leading) {
                Text(label).fontWeight(isSelected ? .bold : .regular)
                if !chapter.title.isEmpty {
                    Text(chapter.title).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            number(c.earlierWords)
            number(c.laterWords)
            number(c.added, color: Palette.added)
            number(c.dropped, color: Palette.dropped)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(chapter.title): \(c.earlierWords) Nepalese words, \(c.laterWords) vulgate words, \(c.added) added, \(c.dropped) dropped")
    }

    private func number(_ value: Int, color: CGColor? = nil) -> some View {
        Text(value, format: .number)
            .monospacedDigit()
            .foregroundStyle(color.map { Color(cgColor: $0) } ?? .primary)
            .frame(width: 70, alignment: .trailing)
    }

    static var header: some View {
        HStack {
            Text("Chapter")
            Spacer()
            ForEach(["NE", "V", "Added", "Dropped"], id: \.self) {
                Text($0).frame(width: 70, alignment: .trailing)
            }
        }
        .font(.caption.weight(.semibold))
    }
}
