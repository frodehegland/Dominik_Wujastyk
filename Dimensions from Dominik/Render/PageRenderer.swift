#if os(visionOS)
import CoreGraphics
import CoreText
import RealityKit
import UIKit

/// A rasterised layer of one tile. CGImage is immutable, so passing it across tasks is safe.
private nonisolated struct TileImage: @unchecked Sendable {
    let layer: Layer
    let image: CGImage
}

/// The reading surface for one chapter: tiles of per-layer textures inside a clipped viewport.
///
/// Hierarchy: `root` (placed in the scene, clips) → `content` (scrolls) → one entity per layer
/// (z from `DepthModel`, opacity from `t`) → one textured quad per tile.
@MainActor
final class PageRenderer {
    let chapter: Chapter
    let layout: PageLayout

    let root = Entity()
    let content = Entity()
    let hitTarget = Entity()
    let background: ModelEntity
    /// Layer entities indexed by `Layer.rawValue`.
    let layers: [Entity]

    private(set) var scroll: Float = 0
    private var tiles: [Int: [ModelEntity]] = [:]
    private var pendingTiles: Set<Int> = []

    static let width = PageLayout.surfaceWidth
    static let height = PageLayout.viewportHeight

    var contentHeight: Float { Float(layout.contentHeight / PageLayout.pixelsPerMeter) }
    var maxScroll: Float { max(0, contentHeight - Self.height) }

    init(chapter: Chapter) {
        self.chapter = chapter
        self.layout = PageLayout(chapter: chapter)

        root.name = "page"
        var clip = ClippingComponent(bounds: BoundingBox(min: [-Self.width / 2 - 0.02, -Self.height / 2, -0.5],
                                                         max: [Self.width / 2 + 0.02, Self.height / 2, 0.5]))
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
        layers = Layer.allCases.map { layer in
            let entity = Entity()
            entity.name = "page-layer-\(layer)"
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

    // MARK: Depth and time

    func apply(depth: DepthModel, t: Float, isVisible: (Layer) -> Bool, animated: Bool) {
        for layer in Layer.allCases {
            let entity = layers[layer.rawValue]
            entity.isEnabled = isVisible(layer)
            entity.components.set(OpacityComponent(opacity: DepthModel.opacity(for: layer, at: t)))
            var transform = entity.transform
            transform.translation.z = depth.z(for: layer)
            if animated {
                entity.move(to: transform, relativeTo: entity.parent, duration: 0.35, timingFunction: .easeInOut)
            } else {
                entity.transform = transform
            }
        }
        // Keep the dark backing just behind the deepest layer.
        background.position.z = -depth.spread - 0.01
    }

    // MARK: Scrolling and tiling

    func setScroll(_ value: Float) {
        scroll = min(max(value, 0), maxScroll)
        content.position.y = Self.height / 2 + scroll
        updateTiles()
    }

    /// Keeps tiles for the visible range plus one above and one below; releases the rest.
    private func updateTiles() {
        let tileHeight = PageLayout.tileHeight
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
        let chapter = chapter
        let layout = layout
        Task {
            let images = await Task.detached(priority: .userInitiated) {
                Layer.allCases.compactMap { layer in
                    Self.rasterise(chapter: chapter, layout: layout, tile: index, layer: layer)
                        .map { TileImage(layer: layer, image: $0) }
                }
            }.value

            var quads: [(layer: Layer, entity: ModelEntity)] = []
            for tileImage in images {
                guard let texture = try? await TextureResource(image: tileImage.image, options: .init(semantic: .color)) else { continue }
                var material = UnlitMaterial()
                material.color = .init(tint: .white, texture: .init(texture))
                material.blending = .transparent(opacity: .init(floatLiteral: 1))
                let quad = ModelEntity(mesh: .generatePlane(width: PageLayout.surfaceWidth, height: PageLayout.tileHeight),
                                       materials: [material])
                quad.name = "tile-\(index)-\(tileImage.layer)"
                quad.position.y = -(Float(index) + 0.5) * PageLayout.tileHeight
                quads.append((tileImage.layer, quad))
            }
            pendingTiles.remove(index)
            // The tile may have scrolled out of range while it was being drawn.
            guard tiles[index] == nil, isWanted(index) else { return }
            for quad in quads {
                layers[quad.layer.rawValue].addChild(quad.entity)
            }
            tiles[index] = quads.map(\.entity)
        }
    }

    private func isWanted(_ index: Int) -> Bool {
        let tileHeight = PageLayout.tileHeight
        let first = Int(floor(scroll / tileHeight)) - 1
        let last = Int(floor((scroll + Self.height) / tileHeight)) + 1
        return (first...last).contains(index)
    }

    // MARK: Hit testing

    /// The item under a point given in `root`-local metres.
    func item(atLocal point: SIMD3<Float>) -> Int? {
        let contentY = point.y - content.position.y
        let pixel = CGPoint(x: CGFloat(point.x + Self.width / 2) * PageLayout.pixelsPerMeter,
                            y: CGFloat(-contentY) * PageLayout.pixelsPerMeter)
        return layout.word(at: pixel)?.item
    }

    /// Top-centre of an item's slot in `root`-local metres.
    func anchor(forItem item: Int) -> SIMD3<Float>? {
        guard let word = layout.words.first(where: { $0.item == item }) else { return nil }
        let x = Float((word.x + word.slotWidth / 2) / PageLayout.pixelsPerMeter) - Self.width / 2
        let y = content.position.y - Float(layout.lineTops[word.line] / PageLayout.pixelsPerMeter)
        return [x, y, 0]
    }

    // MARK: Rasterising

    /// Draws one layer of one tile, or returns nil if the layer has nothing there.
    nonisolated static func rasterise(chapter: Chapter, layout: PageLayout, tile: Int, layer: Layer) -> CGImage? {
        let width = PageLayout.tilePixelWidth
        let height = PageLayout.tilePixelHeight
        let tileTop = CGFloat(tile * height)
        let lines = layout.lines(overlapping: tileTop...(tileTop + CGFloat(height)))
        let words = layout.words(onLines: lines)
        let showsLabels = layer == .kept

        let hasContent = words.contains { word in
            let item = chapter.items[word.item]
            return DepthModel.layers(for: item).contains { $0.layer == layer }
                || (showsLabels && item.change != .kept)
        }
        guard hasContent || (showsLabels && !lines.isEmpty) else { return nil }

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(false)

        /// Converts a top-down pixel y in the chapter to Core Graphics' bottom-up y in this tile.
        func flip(_ y: CGFloat) -> CGFloat { CGFloat(height) - (y - tileTop) }

        let font = PageLayout.bodyFont()
        let color = Palette.color(for: layer)
        for word in words {
            let item = chapter.items[word.item]
            let baseline = layout.lineTops[word.line] + PageLayout.baselineOffset
            for entry in DepthModel.layers(for: item) where entry.layer == layer {
                let line = PageLayout.line(entry.text, font: font, color: color)
                context.textPosition = CGPoint(x: word.x, y: flip(baseline))
                CTLineDraw(line, context)
            }
            // Ghost marks: a hairline on the text plane under every slot that stands off it.
            if showsLabels && item.change != .kept {
                context.setFillColor(Palette.ghost)
                context.fill(CGRect(x: word.x, y: flip(baseline + 5) - 1.5, width: word.slotWidth, height: 1.5))
            }
        }

        if showsLabels {
            let marginFont = PageLayout.marginFont()
            for label in layout.unitLabels where lines.contains(label.line) {
                let id = chapter.unitIDs.indices.contains(label.unit) ? chapter.unitIDs[label.unit] : "?"
                let text = id.hasPrefix("SS.") ? String(id.dropFirst(3)) : id
                let line = PageLayout.line(text, font: marginFont,
                                           color: label.earlierOnly ? Palette.dropped : Palette.muted)
                let textWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                let baseline = layout.lineTops[label.line] + PageLayout.baselineOffset
                context.textPosition = CGPoint(x: PageLayout.leftMargin - textWidth - PageLayout.fontSize,
                                               y: flip(baseline))
                CTLineDraw(line, context)
            }
        }
        return context.makeImage()
    }
}
#endif
