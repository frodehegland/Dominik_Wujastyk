import SwiftUI

/// The window beside the scene: story time, depth, eras and the book table.
struct StoryControlPanel: View {
    @Environment(StoryState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(visionOS)
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    #endif

    var body: some View {
        NavigationSplitView {
            controls
                .navigationTitle("Odyssey in Space")
                .navigationSplitViewColumnWidth(min: 420, ideal: 460)
        } detail: {
            BookTable()
                .navigationTitle("Books")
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
        .onChange(of: state.selectedBook) { _, book in
            // Selecting a book in the table needs the scene to be open.
            if book != nil && !state.isImmersiveSpaceOpen {
                Task { await showWall() }
            }
        }
        #endif
    }

    #if os(visionOS)
    private func showWall() async {
        if case .error = await openImmersiveSpace(id: OdysseyApp.immersiveSpaceID) {
            state.isImmersiveSpaceOpen = false
        }
    }
    #endif

    private var controls: some View {
        Form {
            if let error = state.loadError {
                Section { Label(error, systemImage: "exclamationmark.triangle") }
            } else if state.data == nil {
                Section { ProgressView("Loading the Odyssey…") }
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

            storyTimeSection
            depthSection
            eraSection
            bookSection
            issuesSection
        }
    }

    // MARK: Story time

    private var focusedEra: Era? {
        guard let focus = state.focus else { return nil }
        return state.data?.eras.min { abs($0.position - focus) < abs($1.position - focus) }
    }

    private var storyTimeSection: some View {
        Section {
            HStack {
                Button(state.isPlaying ? "Pause" : "Play",
                       systemImage: state.isPlaying ? "pause.fill" : "play.fill") {
                    state.togglePlay(reduceMotion: reduceMotion)
                }
                .frame(minWidth: 110, alignment: .leading)
                Spacer()
                Text(focusedEra?.label ?? "All story time")
                    .foregroundStyle(focusedEra.map { Color(cgColor: $0.color) } ?? .secondary)
            }

            Slider(value: Binding(get: { state.focus ?? state.focusRange.upperBound },
                                  set: { state.stopPlaying(); state.focus = $0 }),
                   in: state.focusRange) {
                Text("Story time")
            } minimumValueLabel: {
                Text("Past")
            } maximumValueLabel: {
                Text("Future")
            }
            .accessibilityValue(focusedEra?.label ?? "All story time")
            .disabled(state.data == nil)

            Button("Show all story time", systemImage: "circle.dotted") { state.focus(on: nil) }
                .disabled(state.focus == nil)
        } header: {
            Text("Story time")
        } footer: {
            Text("Focus a story time to bring its words forward and fade the rest. Nothing moves.")
        }
    }

    // MARK: Depth

    private var depthSection: some View {
        Section {
            HStack {
                Slider(value: Binding(get: { state.activeSpread }, set: { state.activeSpread = $0 }),
                       in: 0...StoryDepth.maxSpread) {
                    Text("Depth")
                } onEditingChanged: { editing in
                    state.isAdjustingSpread = editing
                }
                .accessibilityValue("\(Int((state.activeSpread * 100).rounded())) centimetres")
                Text("\(Int((state.activeSpread * 100).rounded())) cm")
                    .monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
            }
            HStack {
                Button("Flat", systemImage: "square.3.layers.3d.down.right.slash") { state.activeSpread = 0 }
                    .disabled(state.activeSpread == 0)
                Spacer()
                Button("1 m", systemImage: "ruler") { state.activeSpread = 1 }
                    .disabled(state.activeSpread == 1)
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Depth · \(state.selectedBook == nil ? "Wall" : "Page")")
        } footer: {
            Text("Total depth from the oldest story time (myth, behind the text) to prophecy (in front).")
        }
    }

    // MARK: Eras

    private var eraSection: some View {
        Section {
            if let data = state.data {
                let counts = data.eraCounts()
                ForEach(data.eras.sorted { $0.position < $1.position }) { era in
                    EraRow(era: era, count: counts[era.index],
                           mode: Binding(get: { state.visibility(of: era.index) },
                                         set: { state.setVisibility($0, of: era.index) }),
                           isVisible: state.isVisible(era.index))
                        .contextMenu {
                            Button("Focus this era", systemImage: "scope") { state.focus(on: era) }
                        }
                }
                Button("Show all eras", systemImage: "eye") { state.showAllEras() }
                    .disabled(state.eraVisibility.isEmpty)
            }
        } header: {
            Text("Eras")
        } footer: {
            Text("Only shows just the eras set to Only; Hide removes one era from the rest.")
        }
    }

    // MARK: Book

    private var bookSection: some View {
        Section("Book") {
            if let id = state.selectedBook, let book = state.data?.books[id] {
                Text(book.title).font(.headline)
            } else {
                Text("Wall: the whole poem").foregroundStyle(.secondary)
            }
            HStack {
                Button("Previous", systemImage: "chevron.left") { state.stepBook(by: -1) }
                Spacer()
                if state.selectedBook != nil {
                    Button("Close", systemImage: "xmark") { state.closeBook() }
                    Spacer()
                }
                Button("Next", systemImage: "chevron.right") { state.stepBook(by: 1) }
            }
            .buttonStyle(.borderless)
            .disabled(state.data == nil)
        }
    }

    // MARK: Annotation issues

    @ViewBuilder
    private var issuesSection: some View {
        if let data = state.data {
            Section {
                DisclosureGroup {
                    ForEach(data.issues, id: \.self) { issue in
                        Text(issue).font(.caption.monospaced())
                    }
                } label: {
                    Label(data.issues.isEmpty ? "All annotations applied" : "\(data.issues.count) annotations not applied",
                          systemImage: data.issues.isEmpty ? "checkmark.seal" : "exclamationmark.triangle")
                }
            } footer: {
                Text("Story time comes from storytime.json, a first draft to be corrected.")
            }
        }
    }
}

/// One era: its colour, name and word count, and a Show / Hide / Only switch.
private struct EraRow: View {
    let era: Era
    let count: Int
    @Binding var mode: EraVisibility
    /// Whether the era ends up drawn, given every era's setting.
    let isVisible: Bool

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading) {
                    Text(era.label)
                    Text("\(era.detail) · \(count.formatted()) words")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Circle().fill(Color(cgColor: era.color)).frame(width: 12, height: 12)
            }
            .opacity(isVisible ? 1 : 0.45)
            Spacer()
            Picker(era.label, selection: $mode) {
                ForEach(EraVisibility.allCases) { option in
                    Label(option.rawValue, systemImage: option.symbol).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
        }
    }
}

/// Book table: title, words, share outside the present and a bar of eras; selecting a row opens it.
struct BookTable: View {
    @Environment(StoryState.self) private var state

    var body: some View {
        @Bindable var state = state
        List {
            Section {
                ForEach(state.sortedBooks) { book in
                    Button {
                        state.openBook(book.id)
                    } label: {
                        BookRow(book: book, eras: state.data?.eras ?? [], isSelected: book.id == state.selectedBook)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                BookRow.header
            }
        }
        .toolbar {
            Picker("Sort", selection: $state.bookSort) {
                ForEach(BookSort.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
        }
    }
}

private struct BookRow: View {
    let book: Book
    let eras: [Era]
    let isSelected: Bool

    private var share: String { book.elsewhereShare.formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(book.title).fontWeight(isSelected ? .bold : .regular)
                Text(book.argument.capitalized(with: nil))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            EraBar(counts: book.eraCounts, eras: eras)
                .frame(width: 160, height: 10)
            Text(book.words.count, format: .number)
                .monospacedDigit()
                .frame(width: 70, alignment: .trailing)
            Text(share)
                .monospacedDigit()
                .frame(width: 70, alignment: .trailing)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(book.title): \(book.words.count) words, \(share) told outside the present")
    }

    static var header: some View {
        HStack {
            Text("Book")
            Spacer()
            Text("Story time").frame(width: 160, alignment: .leading)
            Text("Words").frame(width: 70, alignment: .trailing)
            Text("Elsewhere").frame(width: 70, alignment: .trailing)
        }
        .font(.caption.weight(.semibold))
    }
}

/// A stacked bar of a book's words by era, earliest story time on the left.
private struct EraBar: View {
    let counts: [Int]
    let eras: [Era]

    var body: some View {
        let total = max(counts.reduce(0, +), 1)
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(eras.sorted { $0.position < $1.position }) { era in
                    Rectangle()
                        .fill(Color(cgColor: era.color))
                        .frame(width: proxy.size.width * CGFloat(counts[era.index]) / CGFloat(total))
                }
            }
        }
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}
