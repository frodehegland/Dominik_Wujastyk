#if os(visionOS)
import RealityKit
import SwiftUI

// MARK: - Immersive view

struct StoryImmersiveView: View {
    @Environment(StoryState.self) private var state
    @State private var controller = StorySceneController()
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
            if let word = page.word(atLocal: point) {
                state.selectedWord = WordSelection(book: page.book.id, word: word)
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

/// Maps a two-handed pull to a depth spread. Additive, so it also works from a flat scene.
enum SpreadGesture {
    static func spread(from start: Float, magnification: CGFloat) -> Float {
        min(max(start + Float(magnification - 1) * 0.5, 0), StoryDepth.maxSpread)
    }
}

// MARK: - Scene controller

/// Owns the RealityKit entities and applies `StoryState` to them.
@MainActor
final class StorySceneController {
    let root = Entity()
    private let wallRoot = Entity()
    private var panels: [StoryWallRenderer.PanelEntities] = []
    /// Panel entities by `StoryPart.id`, for placing passage cards.
    private var panelsByPart: [Int: Entity] = [:]
    private var passageCard: Entity?
    private var shownPassage: PassageSelection?
    private var wallRuler: StoryRuler?
    private var wallBuilt = false

    /// Positions the page, its ruler, header and word card; the page itself clips.
    private let pageAnchor = Entity()
    private(set) var page: StoryPageRenderer?
    private var pageRuler: StoryRuler?
    private var pageHeader: Entity?
    private var wordCard: Entity?
    private var shownWord: WordSelection?
    private var scrolledParagraph: Int?

    private var appliedWallSpread: Float?
    private var appliedPageSpread: Float?
    private var appliedFocus: Float??

    /// Far enough that the past, up to 1.5 m behind the page at full spread, stays in front of the Wall.
    static let pageDistance: Float = 1.3

    init() {
        root.name = "odyssey"
        wallRoot.name = "wall"
        wallRoot.components.set(OpacityComponent(opacity: 1))
        root.addChild(wallRoot)
        pageAnchor.name = "page-anchor"
        pageAnchor.position = [0, StoryWallLayout.centreHeight, -Self.pageDistance]
        root.addChild(pageAnchor)
    }

    func apply(_ state: StoryState) {
        guard let data = state.data, let layout = state.wallLayout else { return }
        if !wallBuilt { buildWall(data: data, layout: layout, state: state) }

        let focus = state.focus
        let animate = !state.isAdjustingSpread

        // Wall
        let wallDepth = StoryDepth(spread: state.wallSpread)
        let wallSpreadChanged = appliedWallSpread != wallDepth.spread
        for panel in panels {
            for era in data.eras {
                guard let entity = panel.eras[era.index] else { continue }
                entity.isEnabled = state.isVisible(era.index)
                entity.components.set(OpacityComponent(opacity: StoryDepth.opacity(for: era, focus: focus)))
                if wallSpreadChanged {
                    move(entity, z: wallDepth.z(for: era), animated: animate && appliedWallSpread != nil)
                }
            }
        }
        if wallSpreadChanged {
            wallRuler?.update(spread: wallDepth.spread, animated: animate && appliedWallSpread != nil)
            appliedWallSpread = wallDepth.spread
        }
        if appliedFocus != .some(focus) {
            wallRuler?.update(focus: focus)
            pageRuler?.update(focus: focus)
            appliedFocus = .some(focus)
        }

        // Page
        if state.selectedBook != page?.book.id {
            closePage()
            if let id = state.selectedBook { openPage(data.books[id], data: data, state: state) }
            pageRuler?.update(focus: focus)
        }
        wallRoot.components.set(OpacityComponent(opacity: page == nil ? 1 : 0.2))
        wallRuler?.root.isEnabled = page == nil

        if let page, let paragraph = state.pendingParagraph, paragraph != scrolledParagraph {
            page.scroll(toParagraph: paragraph)
            scrolledParagraph = paragraph
        }

        if let page {
            let pageDepth = StoryDepth(spread: state.pageSpread)
            let pageSpreadChanged = appliedPageSpread != pageDepth.spread
            page.apply(depth: pageDepth, focus: focus, isVisible: state.isVisible,
                       animated: animate && pageSpreadChanged && appliedPageSpread != nil)
            if pageSpreadChanged {
                pageRuler?.update(spread: pageDepth.spread, animated: animate && appliedPageSpread != nil)
                appliedPageSpread = pageDepth.spread
                followSelectedWord(state)
            }
        }

        updateWordCard(state, data: data)
        updatePassageCard(state, data: data)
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

    private func buildWall(data: StoryData, layout: StoryWallLayout, state: StoryState) {
        wallBuilt = true
        for panel in layout.panels {
            let entities = StoryWallRenderer.makePanel(panel, eras: data.eras)
            wallRoot.addChild(entities.panel)
            panels.append(entities)
            panelsByPart[panel.part] = entities.panel

            // Movement name above the panel.
            let title = Entity()
            title.components.set(ViewAttachmentComponent(rootView: MetricLabel(text: panel.name, height: 0.045, weight: .semibold)))
            title.position = [0, panel.height / 2 + 0.06, 0]
            entities.panel.addChild(title)

            // One interactive block per book: hover label, pinch to open, VoiceOver.
            for block in panel.blocks {
                let book = data.books[block.book]
                let entity = Entity()
                entity.name = "book-\(book.number)"
                entity.components.set(ViewAttachmentComponent(rootView: BookBlockView(
                    book: book, block: block, part: panel.part, state: state)))
                entity.position = [block.centre.x, block.centre.y, 0.004]
                entities.panel.addChild(entity)
            }
        }

        // The story-time ruler sits at the lower-left corner of the leftmost panel.
        if let first = layout.panels.first, let panelEntity = panels.first?.panel {
            let ruler = StoryRuler(eras: data.eras, labelHeight: 0.022)
            ruler.root.position = [-first.width / 2, -first.height / 2 - 0.04, 0]
            panelEntity.addChild(ruler.root)
            wallRuler = ruler
        }
    }

    // MARK: Page

    private func openPage(_ book: Book, data: StoryData, state: StoryState) {
        let page = StoryPageRenderer(book: book, eras: data.eras)
        pageAnchor.addChild(page.root)
        self.page = page
        appliedPageSpread = nil

        let ruler = StoryRuler(eras: data.eras, labelHeight: 0.014)
        ruler.root.position = [-StoryPageRenderer.width / 2 - 0.04, -StoryPageRenderer.height / 2 - 0.02, 0]
        pageAnchor.addChild(ruler.root)
        pageRuler = ruler

        let header = Entity()
        header.components.set(ViewAttachmentComponent(rootView: PageHeaderView(book: book, state: state)))
        header.position = [0, StoryPageRenderer.height / 2 + 0.08, 0]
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
        scrolledParagraph = nil
    }

    // MARK: Passage card

    /// Shows the actual text of a paragraph picked on the Wall, in front of its strokes.
    private func updatePassageCard(_ state: StoryState, data: StoryData) {
        guard state.selectedPassage != shownPassage else { return }
        passageCard?.removeFromParent()
        passageCard = nil
        shownPassage = state.selectedPassage
        guard let selection = state.selectedPassage, let panel = panelsByPart[selection.part],
              data.books.indices.contains(selection.book) else { return }

        let card = Entity()
        card.name = "passage-card"
        card.components.set(ViewAttachmentComponent(rootView: PassageCard(
            book: data.books[selection.book], paragraph: selection.paragraph, data: data, state: state)))
        // In front of the nearest era, whatever the spread.
        let front = data.eras.map { StoryDepth(spread: state.wallSpread).z(for: $0) }.max() ?? 0
        let halfHeight = StoryWallLayout.panelHeight / 2
        card.position = [selection.point.x, min(max(selection.point.y, -halfHeight + 0.2), halfHeight - 0.2),
                         max(front, 0) + 0.1]
        panel.addChild(card)
        passageCard = card
    }

    // MARK: Word card

    private func updateWordCard(_ state: StoryState, data: StoryData) {
        guard state.selectedWord != shownWord else { return }
        wordCard?.removeFromParent()
        wordCard = nil
        shownWord = state.selectedWord
        guard let selection = state.selectedWord, let page, selection.book == page.book.id else { return }

        let card = Entity()
        card.components.set(ViewAttachmentComponent(rootView: StoryWordCard(
            book: page.book, word: selection.word, data: data,
            onClose: { [weak state] in state?.selectedWord = nil })))
        pageAnchor.addChild(card)
        wordCard = card
        followSelectedWord(state)
    }

    /// Keeps the card above its word, just in front of the word's era, while the page scrolls.
    func followSelectedWord(_ state: StoryState) {
        guard let card = wordCard, let selection = shownWord, let page, let data = state.data,
              let anchor = page.anchor(forWord: selection.word) else { return }
        let era = data.eras[page.book.words[selection.word].era]
        let y = min(max(anchor.y + 0.07, -StoryPageRenderer.height / 2), StoryPageRenderer.height / 2 + 0.1)
        let z = max(StoryDepth(spread: state.pageSpread).z(for: era), 0) + 0.05
        card.position = [anchor.x, y, z]
    }
}
#endif
