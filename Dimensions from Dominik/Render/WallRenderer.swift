#if os(visionOS)
import RealityKit
import UIKit

/// Builds the Wall: one entity per panel, and under it one merged unlit mesh per layer.
///
/// Meshes are merged per panel and layer (6 × 5), not per word. Opacity and z are set on the
/// layer entities, so time and depth changes touch at most 36 entities.
@MainActor
enum WallRenderer {
    struct PanelEntities {
        let panel: Entity
        /// Layer entities indexed by `Layer.rawValue`; nil when the layer is empty on this panel.
        let layers: [Entity?]
        let ghosts: Entity?
    }

    static func makePanel(_ panel: WallPanel) -> PanelEntities {
        let root = Entity()
        root.name = "panel-\(panel.section)"
        let radius = WallLayout.radius
        root.position = [radius * sin(panel.angle), WallLayout.centreHeight, -radius * cos(panel.angle)]
        root.orientation = simd_quatf(angle: -panel.angle, axis: [0, 1, 0])

        var layers: [Entity?] = []
        for layer in Layer.allCases {
            let rects = panel.strokes[layer.rawValue]
            let entity = makeStrokes(rects, height: panel.strokeHeight, color: Palette.color(for: layer),
                                     name: "layer-\(layer)")
            if let entity { root.addChild(entity) }
            layers.append(entity)
        }

        let ghosts = makeStrokes(panel.ghosts, height: panel.ghostHeight, color: Palette.ghost, name: "ghosts")
        if let ghosts { root.addChild(ghosts) }

        return PanelEntities(panel: root, layers: layers, ghosts: ghosts)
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
