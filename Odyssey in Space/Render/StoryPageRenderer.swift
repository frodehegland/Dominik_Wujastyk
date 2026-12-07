#if os(visionOS)
import CoreGraphics
import CoreText
import RealityKit
import UIKit

/// A rasterised era layer of one tile. CGImage is immutable, so passing it across tasks is safe.
private nonisolated struct TileImage: @unchecked Sendable {
    let era: Int
    let image: CGImage
}

/// The reading surface for one book: tiles of per-era textures inside a clipped viewport.
///
/// Hierarchy: `root` (placed in the scene, clips) → `content` (scrolls) → one entity per era
/// (z from `StoryDepth`, opacity from the focus) → one textured quad per tile.
@MainActor
final class StoryPageRenderer {
    let book: Book
    let eras: [Era]
    let layout: StoryPageLayout

    let root = Entity()
    let content = Entity()
    let hitTarget = Entity()
    let background: ModelEntity
    /// Era entities indexed by `Era.index`.
    let layers: [Entity]

    private(set) var scroll: Float = 0
    private var tiles: [Int: [ModelEntity]] = [:]
    private var pendingTiles: Set<Int> = []

    static let width = StoryPageLayout.surfaceWidth
    static let height = StoryPageLayout.viewportHeight

    var contentHeight: Float { Float(layout.contentHeight / StoryPageLayout.pixelsPerMeter) }
    var maxScroll: Float { max(0, contentHeight - Self.height) }

    init(book: Book, eras: [Era]) {
        self.book = book
        self.eras = eras
        self.layout = StoryPageLayout(book: book)

        root.name = "page"
        // Deep enough on z for the full spread in both directions.
        let depth = StoryDepth.maxSpread + 0.1
        var clip = ClippingComponent(bounds: BoundingBox(min: [-Self.width / 2 - 0.02, -Self.height / 2, -depth],
                                                         max: [Self.width / 2 + 0.02, Self.height / 2, depth]))
        clip.featheredEdge = .init(symmetricEdgeInset: [0, 0.025, 0])
        clip.shouldClipChildren = true
        root.components.set(clip)

        var backing = UnlitMaterial(color: UIColor(white: 0.05, alpha: 1))
        backing.blending = .transparent(opacity: 0.55)
        background = ModelEntity(mesh: .generatePlane(width: Self.width + 0.03, height: Self.height, cornerRadius: 0.02),
                                 materials: [backing])
        background.name = "page-background"
        root.addChild(background)

        root.addChild(content)
        layers = eras.map { era in
            let entity = Entity()
            entity.name = "page-era-\(era.id)"
            entity.components.set(OpacityComponent(opacity: 1))
            return entity
        }
        for layer in layers { content.addChild(layer) }

        hitTarget.name = "page-hit"
        hitTarget.components.set(CollisionComponent(shapes: [.generateBox(width: Self.width, height: Self.height, depth: 0.004)]))
        hitTarget.components.set(InputTargetComponent())
        root.addChild(hitTarget)

        setScroll(0)
    }

    // MARK: Depth and focus

    func apply(depth: StoryDepth, focus: Float?, isVisible: (Int) -> Bool, animated: Bool) {
        for era in eras {
            let entity = layers[era.index]
            entity.isEnabled = isVisible(era.index)
            entity.components.set(OpacityComponent(opacity: StoryDepth.opacity(for: era, focus: focus)))
            var transform = entity.transform
            transform.translation.z = depth.z(for: era)
            if animated {
                entity.move(to: transform, relativeTo: entity.parent, duration: 0.35, timingFunction: .easeInOut)
            } else {
                entity.transform = transform
            }
        }
        // Keep the dark backing just behind the deepest era.
        let deepest = eras.map { depth.z(for: $0) }.min() ?? 0
        background.position.z = min(deepest, 0) - 0.01
    }

    // MARK: Scrolling and tiling

    func setScroll(_ value: Float) {
        scroll = min(max(value, 0), maxScroll)
        content.position.y = Self.height / 2 + scroll
        updateTiles()
    }

    /// Scrolls so the paragraph's first line sits a little below the top of the viewport.
    func scroll(toParagraph paragraph: Int) {
        guard let label = layout.marginLabels.first(where: { $0.paragraph == paragraph }) else { return }
        setScroll(Float(layout.lineTops[label.line] / StoryPageLayout.pixelsPerMeter) - 0.04)
    }

    /// Keeps tiles for the visible range plus one above and one below; releases the rest.
    private func updateTiles() {
        let tileHeight = StoryPageLayout.tileHeight
        let first = max(0, Int(floor(scroll / tileHeight)) - 1)
        let last = min(layout.tileCount - 1, Int(floor((scroll + Self.height) / tileHeight)) + 1)
        guard first <= last else { return }
        let wanted = Set(first...last)

        for (index, entities) in tiles where !wanted.contains(index) {
            for entity in entities { entity.removeFromParent() }
            tiles[index] = nil
        }
        for index in wanted where tiles[index] == nil && !pendingTiles.contains(index) {
            buildTile(index)
        }
    }

    private func buildTile(_ index: Int) {
        pendingTiles.insert(index)
        let book = book
        let eras = eras
        let layout = layout
        Task {
            let images = await Task.detached(priority: .userInitiated) {
                eras.compactMap { era in
                    Self.rasterise(book: book, era: era, layout: layout, tile: index)
                        .map { TileImage(era: era.index, image: $0) }
                }
            }.value

            var quads: [(era: Int, entity: ModelEntity)] = []
            for tileImage in images {
                guard let texture = try? await TextureResource(image: tileImage.image, options: .init(semantic: .color)) else { continue }
                var material = UnlitMaterial()
                material.color = .init(tint: .white, texture: .init(texture))
                material.blending = .transparent(opacity: .init(floatLiteral: 1))
                let quad = ModelEntity(mesh: .generatePlane(width: StoryPageLayout.surfaceWidth, height: StoryPageLayout.tileHeight),
                                       materials: [material])
                quad.name = "tile-\(index)-\(tileImage.era)"
                quad.position.y = -(Float(index) + 0.5) * StoryPageLayout.tileHeight
                quads.append((tileImage.era, quad))
            }
            pendingTiles.remove(index)
            // The tile may have scrolled out of range while it was being drawn.
            guard tiles[index] == nil, isWanted(index) else { return }
            for quad in quads {
                layers[quad.era].addChild(quad.entity)
            }
            tiles[index] = quads.map(\.entity)
        }
    }

    private func isWanted(_ index: Int) -> Bool {
        let tileHeight = StoryPageLayout.tileHeight
        let first = Int(floor(scroll / tileHeight)) - 1
        let last = Int(floor((scroll + Self.height) / tileHeight)) + 1
        return (first...last).contains(index)
    }

    // MARK: Hit testing

    /// The word under a point given in `root`-local metres.
    func word(atLocal point: SIMD3<Float>) -> Int? {
        let contentY = point.y - content.position.y
        let pixel = CGPoint(x: CGFloat(point.x + Self.width / 2) * StoryPageLayout.pixelsPerMeter,
                            y: CGFloat(-contentY) * StoryPageLayout.pixelsPerMeter)
        return layout.word(at: pixel)?.word
    }

    /// Top-centre of a word in `root`-local metres, on the text plane.
    func anchor(forWord index: Int) -> SIMD3<Float>? {
        guard let word = layout.words.first(where: { $0.word == index }) else { return nil }
        let x = Float((word.x + word.width / 2) / StoryPageLayout.pixelsPerMeter) - Self.width / 2
        let y = content.position.y - Float(layout.lineTops[word.line] / StoryPageLayout.pixelsPerMeter)
        return [x, y, 0]
    }

    // MARK: Rasterising

    /// Draws one era of one tile, or returns nil if the era has nothing there.
    /// The present layer also carries the paragraph addresses and the ghost hairlines.
    nonisolated static func rasterise(book: Book, era: Era, layout: StoryPageLayout, tile: Int) -> CGImage? {
        let width = StoryPageLayout.tilePixelWidth
        let height = StoryPageLayout.tilePixelHeight
        let tileTop = CGFloat(tile * height)
        let lines = layout.lines(overlapping: tileTop...(tileTop + CGFloat(height)))
        let words = layout.words(onLines: lines)
        let isPlane = era.index == StoryData.presentIndex

        guard !lines.isEmpty, isPlane || words.contains(where: { book.words[$0.word].era == era.index }) else {
            return nil
        }

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(false)

        /// Converts a top-down pixel y in the book to Core Graphics' bottom-up y in this tile.
        func flip(_ y: CGFloat) -> CGFloat { CGFloat(height) - (y - tileTop) }

        let font = StoryPageLayout.bodyFont()
        for placed in words {
            let word = book.words[placed.word]
            let baseline = layout.lineTops[placed.line] + StoryPageLayout.baselineOffset
            if word.era == era.index {
                let line = StoryPageLayout.line(word.text, font: font, color: era.color)
                context.textPosition = CGPoint(x: placed.x, y: flip(baseline))
                CTLineDraw(line, context)
            } else if isPlane {
                // Ghost mark: a hairline on the text plane under every word that stands off it.
                context.setFillColor(StoryPalette.ghost)
                context.fill(CGRect(x: placed.x, y: flip(baseline + 5) - 1.5, width: placed.width, height: 1.5))
            }
        }

        if isPlane {
            let marginFont = StoryPageLayout.marginFont()
            for label in layout.marginLabels where lines.contains(label.line) {
                let line = StoryPageLayout.line(book.paragraphs[label.paragraph].address, font: marginFont,
                                                color: StoryPalette.muted)
                let textWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                let baseline = layout.lineTops[label.line] + StoryPageLayout.baselineOffset
                context.textPosition = CGPoint(x: StoryPageLayout.leftMargin - textWidth - StoryPageLayout.fontSize,
                                               y: flip(baseline))
                CTLineDraw(line, context)
            }
        }
        return context.makeImage()
    }
}
#endif
