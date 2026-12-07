#if os(visionOS)
import RealityKit
import SwiftUI

// MARK: - Story-time ruler

/// A thin bar along z with one tick per era, at the era's depth. Scales with the spread.
/// The focused era's label brightens; labels stagger in height so neighbours don't collide.
@MainActor
final class StoryRuler {
    let root = Entity()
    private let bar: ModelEntity
    private let eras: [Era]
    private var ticks: [Entity] = []
    private var labels: [Entity] = []

    init(eras: [Era], labelHeight: Float) {
        self.eras = eras
        root.name = "ruler"
        var material = UnlitMaterial(color: UIColor(cgColor: StoryPalette.muted))
        material.blending = .transparent(opacity: 0.8)
        bar = ModelEntity(mesh: .generateBox(width: 0.002, height: 0.002, depth: 1), materials: [material])
        root.addChild(bar)

        for era in eras {
            let tick = Entity()
            var tickMaterial = UnlitMaterial(color: UIColor(cgColor: era.color))
            tickMaterial.blending = .transparent(opacity: 0.9)
            tick.addChild(ModelEntity(mesh: .generateBox(width: 0.02, height: 0.002, depth: 0.002), materials: [tickMaterial]))

            let label = Entity()
            label.components.set(ViewAttachmentComponent(rootView: MetricLabel(
                text: era.label, height: labelHeight, weight: .medium, color: Color(cgColor: era.color))))
            label.components.set(OpacityComponent(opacity: 1))
            // Alternate rows below the bar.
            label.position = [0, -labelHeight * (era.index.isMultiple(of: 2) ? 1.2 : 2.5), 0]
            tick.addChild(label)

            root.addChild(tick)
            ticks.append(tick)
            labels.append(label)
        }
        update(spread: 0, animated: false)
    }

    func update(spread: Float, animated: Bool) {
        let positions = eras.map(\.position)
        let low = (positions.min() ?? 0) * spread
        let high = (positions.max() ?? 0) * spread
        let length = max(high - low, 0.0001)
        var targets: [(Entity, Transform)] = [
            (bar, Transform(scale: [1, 1, length], translation: [0, 0, (low + high) / 2])),
        ]
        for (era, tick) in zip(eras, ticks) {
            targets.append((tick, Transform(translation: [0, 0, era.position * spread])))
        }
        for (entity, transform) in targets {
            if animated {
                entity.move(to: transform, relativeTo: root, duration: 0.35, timingFunction: .easeInOut)
            } else {
                entity.transform = transform
            }
        }
        // When flat, every label would sit on the same spot; show only the present.
        for era in eras {
            ticks[era.index].isEnabled = spread > 0.05 || era.index == StoryData.presentIndex
        }
    }

    func update(focus: Float?) {
        for era in eras {
            labels[era.index].components.set(OpacityComponent(opacity: StoryDepth.opacity(for: era, focus: focus)))
        }
    }
}

// MARK: - Attachment views

/// Text sized in metres, for labels in the immersive space.
struct MetricLabel: View {
    let text: String
    let height: Float
    var weight: Font.Weight = .regular
    var color: Color = .white

    @PhysicalMetric(from: .meters) private var pointsPerMeter = 1.0

    var body: some View {
        Text(text)
            .font(.system(size: CGFloat(height) * pointsPerMeter, weight: weight))
            .foregroundStyle(color)
            .fixedSize()
    }
}

/// An invisible block over one book on the Wall. Looking at it shows the title and share;
/// pinching it shows the actual text of the paragraph under the pinch.
struct BookBlockView: View {
    let book: Book
    let block: BookBlock
    let part: Int
    let state: StoryState

    @PhysicalMetric(from: .meters) private var pointsPerMeter = 1.0
    @State private var magnifyStart: Float?

    private var summary: String {
        let share = book.elsewhereShare.formatted(.percent.precision(.fractionLength(0)))
        return "\(book.title)  —  \(share) told outside the present · \(book.words.count.formatted()) words"
    }

    var body: some View {
        let width = CGFloat(block.width) * pointsPerMeter
        let height = CGFloat(block.height) * pointsPerMeter
        let textSize = 0.011 * pointsPerMeter

        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(.white.opacity(0.07))
                .stroke(.white.opacity(0.7), lineWidth: 0.0015 * pointsPerMeter)
                .hoverEffect { effect, isActive, _ in effect.opacity(isActive ? 1 : 0) }

            Text(summary)
                .font(.system(size: textSize, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, textSize * 0.5)
                .padding(.vertical, textSize * 0.15)
                .background(.black.opacity(0.8), in: .rect(cornerRadius: textSize * 0.3))
                .frame(maxWidth: width, alignment: .leading)
                .hoverEffect { effect, isActive, _ in effect.opacity(isActive ? 1 : 0) }
        }
        .frame(width: width, height: height)
        .contentShape(.rect)
        .hoverEffectGroup()
        .onTapGesture(coordinateSpace: .local) { location in
            // With a book open, pinching the Wall counts as "outside" and closes the Page.
            if state.selectedBook != nil {
                state.closeBook()
                return
            }
            // Points from the block's top-left to panel-local metres.
            let x = block.left + Float(location.x / pointsPerMeter)
            let y = block.top - Float(location.y / pointsPerMeter)
            guard let paragraph = block.paragraph(atY: y) else { return }
            let selection = PassageSelection(book: book.id, paragraph: paragraph, part: part, point: [x, y])
            if state.selectedPassage?.book == selection.book && state.selectedPassage?.paragraph == paragraph {
                state.selectedPassage = nil
            } else {
                state.selectedPassage = selection
            }
        }
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let start = magnifyStart ?? state.wallSpread
                    magnifyStart = start
                    state.isAdjustingSpread = true
                    state.wallSpread = SpreadGesture.spread(from: start, magnification: value.magnification)
                }
                .onEnded { _ in
                    magnifyStart = nil
                    state.isAdjustingSpread = false
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .accessibilityHint("Shows the text of the passage")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Open book") { state.openBook(book.id) }
    }
}

/// The actual text of one paragraph picked on the Wall, each word in its era's colour.
struct PassageCard: View {
    let book: Book
    let paragraph: Int
    let data: StoryData
    let state: StoryState

    private var passage: StoryParagraph { book.paragraphs[paragraph] }

    /// The paragraph as one Text, coloured run by run where the era changes.
    private var text: Text {
        var result = AttributedString()
        let words = book.words[passage.words]
        var index = words.startIndex
        while index < words.endIndex {
            let era = words[index].era
            var end = index
            while end < words.endIndex && words[end].era == era { end += 1 }
            var run = AttributedString(words[index..<end].map(\.text).joined(separator: " ") + " ")
            run.foregroundColor = Color(cgColor: data.eras[era].color)
            result += run
            index = end
        }
        return Text(result)
    }

    /// Eras in this paragraph, in reading order.
    private var eras: [Era] {
        var seen: [Int] = []
        for word in book.words[passage.words] where !seen.contains(word.era) { seen.append(word.era) }
        return seen.map { data.eras[$0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(book.title) · ¶ \(passage.address)")
                        .font(.headline)
                    HStack(spacing: 10) {
                        ForEach(eras) { era in
                            Label(era.label, systemImage: "circle.fill")
                                .font(.caption)
                                .foregroundStyle(Color(cgColor: era.color))
                        }
                    }
                }
                Spacer()
                Button("Close", systemImage: "xmark") { state.selectedPassage = nil }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
            }
            if let note = data.notes[passage.address]?.note {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                text
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 340)
            .fixedSize(horizontal: false, vertical: true)
            Button("Read in book", systemImage: "book") {
                state.openBook(book.id, atParagraph: paragraph)
            }
        }
        .padding(24)
        .frame(width: 520)
        .glassBackgroundEffect()
    }
}

/// Title, argument and navigation above the Page.
struct PageHeaderView: View {
    let book: Book
    let state: StoryState

    @PhysicalMetric(from: .meters) private var pointsPerMeter = 1.0

    var body: some View {
        HStack(spacing: 0.015 * pointsPerMeter) {
            Button("Previous", systemImage: "chevron.left") { state.stepBook(by: -1) }
                .labelStyle(.iconOnly)
                .disabled(book.id == 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.title3.weight(.semibold))
                Text(book.argument.capitalized(with: nil))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button("Next", systemImage: "chevron.right") { state.stepBook(by: 1) }
                .labelStyle(.iconOnly)
                .disabled(book.id == (state.data?.books.count ?? 1) - 1)
            Button("Close", systemImage: "xmark") { state.closeBook() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(width: CGFloat(StoryPageRenderer.width) * pointsPerMeter)
        .glassBackgroundEffect()
    }
}
#endif
