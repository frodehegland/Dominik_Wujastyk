#if os(visionOS)
import RealityKit
import SwiftUI

// MARK: - Immersive view

struct TracesImmersiveView: View {
    @Environment(TracesState.self) private var state
    @State private var controller = SceneController()
    @State private var dragStartScroll: Float?
    @State private var magnifyStartSpread: Float?

    var body: some View {
        RealityView { content in
            content.add(controller.root)
        } update: { _ in
            controller.apply(state)
        }
        .gesture(tap)
        .gesture(scroll)
        .simultaneousGesture(pull)
        .onAppear { state.isImmersiveSpaceOpen = true }
        .onDisappear { state.isImmersiveSpaceOpen = false }
    }

    /// Pinching a word on the Page opens its card; pinching the page between words closes it.
    private var tap: some Gesture {
        SpatialTapGesture().targetedToAnyEntity().onEnded { value in
            guard let page = controller.page, value.entity == page.hitTarget else { return }
            let point = value.convert(value.location3D, from: .local, to: page.root)
            if let item = page.item(atLocal: point), let anchor = page.anchor(forItem: item) {
                state.selectedWord = WordSelection(chapter: page.chapter.id, item: item, anchor: anchor)
            } else {
                state.selectedWord = nil
            }
        }
    }

    /// Dragging on the Page scrolls it.
    private var scroll: some Gesture {
        DragGesture().targetedToAnyEntity()
            .onChanged { value in
                guard let page = controller.page, value.entity == page.hitTarget else { return }
                let start = value.convert(value.startLocation3D, from: .local, to: page.root)
                let now = value.convert(value.location3D, from: .local, to: page.root)
                let origin = dragStartScroll ?? page.scroll
                dragStartScroll = origin
                page.setScroll(origin + (now.y - start.y))
                controller.followSelectedWord(state)
            }
            .onEnded { _ in dragStartScroll = nil }
    }

    /// A two-handed pull on the Page changes its depth spread.
    private var pull: some Gesture {
        MagnifyGesture().targetedToAnyEntity()
            .onChanged { value in
                guard let page = controller.page, value.entity == page.hitTarget else { return }
                let start = magnifyStartSpread ?? state.pageSpread
                magnifyStartSpread = start
                state.isAdjustingSpread = true
                state.pageSpread = SpreadGesture.spread(from: start, magnification: value.magnification)
            }
            .onEnded { _ in
                magnifyStartSpread = nil
                state.isAdjustingSpread = false
            }
    }
}

/// Maps a two-handed pull to a depth spread. Additive, so it also works from D = 0.
enum SpreadGesture {
    static func spread(from start: Float, magnification: CGFloat) -> Float {
        min(max(start + Float(magnification - 1) * 0.2, 0), DepthModel.maxSpread)
    }
}

// MARK: - Scene controller

/// Owns the RealityKit entities and applies `TracesState` to them.
@MainActor
final class SceneController {
    let root = Entity()
    private let wallRoot = Entity()
    private var panels: [WallRenderer.PanelEntities] = []
    private var wallRuler: Ruler?
    private var wallBuilt = false

    /// Positions the page, its ruler, header and word card; the page itself clips.
    private let pageAnchor = Entity()
    private(set) var page: PageRenderer?
    private var pageRuler: Ruler?
    private var pageHeader: Entity?
    private var wordCard: Entity?
    private var shownWord: WordSelection?

    private var appliedWallSpread: Float?
    private var appliedPageSpread: Float?

    static let pageDistance: Float = 1.2

    init() {
        root.name = "traces"
        wallRoot.name = "wall"
        wallRoot.components.set(OpacityComponent(opacity: 1))
        root.addChild(wallRoot)
        pageAnchor.name = "page-anchor"
        pageAnchor.position = [0, WallLayout.centreHeight, -Self.pageDistance]
        root.addChild(pageAnchor)
    }

    func apply(_ state: TracesState) {
        guard let data = state.data, let layout = state.wallLayout else { return }
        if !wallBuilt { buildWall(data: data, layout: layout, state: state) }

        let t = state.t
        let animate = !state.isAdjustingSpread

        // Wall
        let wallDepth = DepthModel(spread: state.wallSpread)
        let wallSpreadChanged = appliedWallSpread != wallDepth.spread
        for panel in panels {
            for layer in Layer.allCases {
                guard let entity = panel.layers[layer.rawValue] else { continue }
                entity.isEnabled = state.isVisible(layer)
                entity.components.set(OpacityComponent(opacity: DepthModel.opacity(for: layer, at: t)))
                if wallSpreadChanged {
                    move(entity, z: wallDepth.z(for: layer), animated: animate && appliedWallSpread != nil)
                }
            }
        }
        if wallSpreadChanged {
            wallRuler?.update(spread: wallDepth.spread, animated: animate && appliedWallSpread != nil)
            appliedWallSpread = wallDepth.spread
        }

        // Page
        if state.selectedChapter != page?.chapter.id {
            closePage()
            if let id = state.selectedChapter { openPage(data.chapters[id], data: data, state: state) }
        }
        wallRoot.components.set(OpacityComponent(opacity: page == nil ? 1 : 0.25))
        wallRuler?.root.isEnabled = page == nil

        if let page {
            let pageDepth = DepthModel(spread: state.pageSpread)
            let pageSpreadChanged = appliedPageSpread != pageDepth.spread
            page.apply(depth: pageDepth, t: t, isVisible: state.isVisible,
                       animated: animate && pageSpreadChanged && appliedPageSpread != nil)
            if pageSpreadChanged {
                pageRuler?.update(spread: pageDepth.spread, animated: animate && appliedPageSpread != nil)
                appliedPageSpread = pageDepth.spread
            }
        }

        updateWordCard(state)
    }

    private func move(_ entity: Entity, z: Float, animated: Bool) {
        var transform = entity.transform
        transform.translation.z = z
        if animated {
            entity.move(to: transform, relativeTo: entity.parent, duration: 0.35, timingFunction: .easeInOut)
        } else {
            entity.transform = transform
        }
    }

    // MARK: Wall

    private func buildWall(data: TracesData, layout: WallLayout, state: TracesState) {
        wallBuilt = true
        for panel in layout.panels {
            let entities = WallRenderer.makePanel(panel)
            wallRoot.addChild(entities.panel)
            panels.append(entities)

            // Section name above the panel.
            let title = Entity()
            title.components.set(ViewAttachmentComponent(rootView: MetricLabel(text: panel.name, height: 0.05, weight: .semibold)))
            title.position = [0, panel.height / 2 + 0.06, 0]
            entities.panel.addChild(title)

            // One interactive block per chapter: hover label, pinch to open, VoiceOver.
            for block in panel.blocks {
                let chapter = data.chapters[block.chapter]
                let entity = Entity()
                entity.name = "chapter-\(chapter.id)"
                entity.components.set(ViewAttachmentComponent(rootView: ChapterBlockView(
                    chapter: chapter, label: data.chapterLabel(chapter),
                    size: [block.width, block.height], state: state)))
                entity.position = [block.centre.x, block.centre.y, 0.004]
                entities.panel.addChild(entity)
            }
        }

        // The time ruler sits at the lower-left corner of the leftmost panel.
        if let first = layout.panels.first, let panelEntity = panels.first?.panel {
            let ruler = Ruler(labelHeight: 0.025)
            ruler.root.position = [-first.width / 2, -first.height / 2 - 0.03, 0]
            panelEntity.addChild(ruler.root)
            wallRuler = ruler
        }
    }

    // MARK: Page

    private func openPage(_ chapter: Chapter, data: TracesData, state: TracesState) {
        let page = PageRenderer(chapter: chapter)
        pageAnchor.addChild(page.root)
        self.page = page
        appliedPageSpread = nil

        let ruler = Ruler(labelHeight: 0.014)
        ruler.root.position = [-PageRenderer.width / 2 - 0.03, -PageRenderer.height / 2 - 0.02, 0]
        pageAnchor.addChild(ruler.root)
        pageRuler = ruler

        let header = Entity()
        header.components.set(ViewAttachmentComponent(rootView: PageHeaderView(
            chapter: chapter, label: data.chapterLabel(chapter), state: state)))
        header.position = [0, PageRenderer.height / 2 + 0.07, 0]
        pageAnchor.addChild(header)
        pageHeader = header
    }

    private func closePage() {
        page?.root.removeFromParent()
        pageRuler?.root.removeFromParent()
        pageHeader?.removeFromParent()
        wordCard?.removeFromParent()
        page = nil
        pageRuler = nil
        pageHeader = nil
        wordCard = nil
        shownWord = nil
    }

    // MARK: Word card

    private func updateWordCard(_ state: TracesState) {
        guard state.selectedWord != shownWord else { return }
        wordCard?.removeFromParent()
        wordCard = nil
        shownWord = state.selectedWord
        guard let selection = state.selectedWord, let page, selection.chapter == page.chapter.id else { return }

        let card = Entity()
        card.components.set(ViewAttachmentComponent(rootView: WordCard(
            chapter: page.chapter, item: selection.item, onClose: { [weak state] in state?.selectedWord = nil })))
        pageAnchor.addChild(card)
        wordCard = card
        followSelectedWord(state)
    }

    /// Keeps the card above its word while the page scrolls.
    func followSelectedWord(_ state: TracesState) {
        guard let card = wordCard, let selection = shownWord, let page,
              let anchor = page.anchor(forItem: selection.item) else { return }
        let y = min(max(anchor.y + 0.07, -PageRenderer.height / 2), PageRenderer.height / 2 + 0.1)
        card.position = [anchor.x, y, state.pageSpread + 0.05]
    }
}

// MARK: - Time ruler

/// A thin bar along z with ticks at −D (878) and +D (1938). Scales with D.
@MainActor
final class Ruler {
    let root = Entity()
    private let bar: ModelEntity
    private let back = Entity()
    private let front = Entity()

    init(labelHeight: Float) {
        root.name = "ruler"
        var material = UnlitMaterial(color: UIColor(cgColor: Palette.muted))
        material.blending = .transparent(opacity: 0.8)
        bar = ModelEntity(mesh: .generateBox(width: 0.002, height: 0.002, depth: 1), materials: [material])
        root.addChild(bar)

        for (entity, text, color) in [(back, "878 CE · Nepalese", Palette.dropped), (front, "1938 · Vulgate", Palette.added)] {
            let tick = ModelEntity(mesh: .generateBox(width: 0.02, height: 0.002, depth: 0.002), materials: [material])
            entity.addChild(tick)
            let label = Entity()
            label.components.set(ViewAttachmentComponent(rootView: MetricLabel(
                text: text, height: labelHeight, weight: .medium, color: Color(cgColor: color))))
            label.position = [0, -labelHeight * 1.2, 0]
            entity.addChild(label)
            root.addChild(entity)
        }
        update(spread: 0, animated: false)
    }

    func update(spread: Float, animated: Bool) {
        let length = max(2 * spread, 0.0001)
        let z = DepthModel.direction * spread
        let targets: [(Entity, Transform)] = [
            (bar, Transform(scale: [1, 1, length])),
            (back, Transform(translation: [0, 0, -z])),
            (front, Transform(translation: [0, 0, z])),
        ]
        for (entity, transform) in targets {
            if animated {
                entity.move(to: transform, relativeTo: root, duration: 0.35, timingFunction: .easeInOut)
            } else {
                entity.transform = transform
            }
        }
        // At D = 0 the two labels would overlap; show only one.
        back.isEnabled = spread > 0.005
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

/// An invisible block over one chapter on the Wall. Looking at it shows the title and counts.
struct ChapterBlockView: View {
    let chapter: Chapter
    let label: String
    let size: SIMD2<Float>
    let state: TracesState

    @PhysicalMetric(from: .meters) private var pointsPerMeter = 1.0
    @State private var magnifyStart: Float?

    private var summary: String {
        let c = chapter.counts
        let title = chapter.title.isEmpty ? label : "\(label) · \(chapter.title)"
        return "\(title)  —  NE \(c.earlierWords) · V \(c.laterWords) · +\(c.added) added · −\(c.dropped) dropped"
    }

    var body: some View {
        let width = CGFloat(size.x) * pointsPerMeter
        let height = CGFloat(size.y) * pointsPerMeter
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
        .onTapGesture {
            // With a chapter open, pinching the Wall counts as "outside" and closes the Page.
            if state.selectedChapter != nil {
                state.closeChapter()
            } else {
                state.openChapter(chapter.id)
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
        .accessibilityHint("Opens the chapter for reading")
        .accessibilityAddTraits(.isButton)
    }
}

/// Title and navigation above the Page.
struct PageHeaderView: View {
    let chapter: Chapter
    let label: String
    let state: TracesState

    @PhysicalMetric(from: .meters) private var pointsPerMeter = 1.0

    var body: some View {
        let c = chapter.counts
        HStack(spacing: 0.015 * pointsPerMeter) {
            Button("Previous", systemImage: "chevron.left") { state.stepChapter(by: -1) }
                .labelStyle(.iconOnly)
                .disabled(chapter.id == 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(chapter.title.isEmpty ? label : "\(label) · \(chapter.title)")
                    .font(.title3.weight(.semibold))
                Text("NE \(c.earlierWords) words · V \(c.laterWords) words · \(c.added) added · \(c.dropped) dropped")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Next", systemImage: "chevron.right") { state.stepChapter(by: 1) }
                .labelStyle(.iconOnly)
                .disabled(chapter.id == (state.data?.chapters.count ?? 1) - 1)
            Button("Close", systemImage: "xmark") { state.closeChapter() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(width: CGFloat(PageRenderer.width) * pointsPerMeter)
        .glassBackgroundEffect()
    }
}
#endif
