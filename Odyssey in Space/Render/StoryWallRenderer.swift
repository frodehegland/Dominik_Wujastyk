#if os(visionOS)
import RealityKit
import UIKit

/// Builds the Wall: one entity per panel, and under it one merged unlit mesh per era.
///
/// Meshes are merged per panel and era (5 × 9), not per word, so depth and focus changes
/// touch at most 45 entities.
@MainActor
enum StoryWallRenderer {
    struct PanelEntities {
        let panel: Entity
        /// Era entities indexed by `Era.index`; nil when the era is absent from this panel.
        let eras: [Entity?]
        let ghosts: Entity?
    }

    static func makePanel(_ panel: StoryWallPanel, eras: [Era]) -> PanelEntities {
        let root = Entity()
        root.name = "panel-\(panel.part)"
        let radius = StoryWallLayout.radius
        root.position = [radius * sin(panel.angle), StoryWallLayout.centreHeight, -radius * cos(panel.angle)]
        root.orientation = simd_quatf(angle: -panel.angle, axis: [0, 1, 0])

        var entities: [Entity?] = []
        for era in eras {
            let entity = makeStrokes(panel.strokes[era.index], height: panel.strokeHeight,
                                     color: era.color, name: "era-\(era.id)")
            if let entity { root.addChild(entity) }
            entities.append(entity)
        }

        let ghosts = makeStrokes(panel.ghosts, height: panel.ghostHeight, color: StoryPalette.ghost, name: "ghosts")
        if let ghosts { root.addChild(ghosts) }

        return PanelEntities(panel: root, eras: entities, ghosts: ghosts)
    }

    /// A single mesh of flat quads; `rects` are top-left corners in panel-local metres.
    static func makeStrokes(_ rects: [StrokeRect], height: Float, color: CGColor, name: String) -> Entity? {
        guard !rects.isEmpty else { return nil }
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(rects.count * 4)
        indices.reserveCapacity(rects.count * 6)
        for rect in rects {
            let base = UInt32(positions.count)
            let left = rect.x, right = rect.x + rect.width
            let top = rect.y, bottom = rect.y - height
            positions.append([left, bottom, 0])
            positions.append([right, bottom, 0])
            positions.append([right, top, 0])
            positions.append([left, top, 0])
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }
        var descriptor = MeshDescriptor(name: name)
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)

        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        var material = UnlitMaterial(color: UIColor(cgColor: color))
        material.blending = .transparent(opacity: .init(floatLiteral: Float(color.alpha)))
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.name = name
        entity.components.set(OpacityComponent(opacity: 1))
        return entity
    }
}
#endif
