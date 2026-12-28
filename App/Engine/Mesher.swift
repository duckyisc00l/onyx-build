import Foundation

/// Builds triangle lists for a chunk. Each vertex is 6 floats: x y z u v light.
struct ChunkMesh {
    var opaque: [Float] = []
    var translucent: [Float] = []
}

/// Atlas tile index for each block face, filled in by the texture atlas.
struct TileTable {
    var top = [Int](repeating: 0, count: 256)
    var bottom = [Int](repeating: 0, count: 256)
    var side = [Int](repeating: 0, count: 256)
    var tilesPerRow = 16
}

private struct Face {
    let normal: (Int, Int, Int)
    let corners: [(Float, Float, Float)]   // BL, TL, TR, BR seen from outside
    let uvs: [(Float, Float)]
    let shade: Float
    let kind: Int                          // 0 top, 1 bottom, 2 side
}

private let FACES: [Face] = [
    Face(normal: (1, 0, 0), corners: [(1, 0, 1), (1, 1, 1), (1, 1, 0), (1, 0, 0)],
         uvs: [(0, 1), (0, 0), (1, 0), (1, 1)], shade: 0.8, kind: 2),
    Face(normal: (-1, 0, 0), corners: [(0, 0, 0), (0, 1, 0), (0, 1, 1), (0, 0, 1)],
         uvs: [(0, 1), (0, 0), (1, 0), (1, 1)], shade: 0.8, kind: 2),
    Face(normal: (0, 0, 1), corners: [(0, 0, 1), (0, 1, 1), (1, 1, 1), (1, 0, 1)],
         uvs: [(0, 1), (0, 0), (1, 0), (1, 1)], shade: 0.65, kind: 2),
    Face(normal: (0, 0, -1), corners: [(1, 0, 0), (1, 1, 0), (0, 1, 0), (0, 0, 0)],
         uvs: [(0, 1), (0, 0), (1, 0), (1, 1)], shade: 0.65, kind: 2),
    Face(normal: (0, 1, 0), corners: [(0, 1, 0), (0, 1, 1), (1, 1, 1), (1, 1, 0)],
         uvs: [(0, 0), (0, 1), (1, 1), (1, 0)], shade: 1.0, kind: 0),
    Face(normal: (0, -1, 0), corners: [(0, 0, 1), (0, 0, 0), (1, 0, 0), (1, 0, 1)],
         uvs: [(0, 0), (0, 1), (1, 1), (1, 0)], shade: 0.5, kind: 1),
]

enum Mesher {
    static func build(chunk c: Chunk, world: World, tiles: TileTable) -> ChunkMesh {
        var mesh = ChunkMesh()
        mesh.opaque.reserveCapacity(60_000)
        let ox = c.pos.x * CHUNK_W, oz = c.pos.z * CHUNK_W
        let tpr = Float(tiles.tilesPerRow)
        let inset: Float = 0.0008

        @inline(__always) func at(_ x: Int, _ y: Int, _ z: Int) -> Block {
            if y < 0 { return .bedrock }
            if y >= CHUNK_H { return .air }
            if x >= 0 && x < CHUNK_W && z >= 0 && z < CHUNK_W { return c.get(x, y, z) }
            return world.block(ox + x, y, oz + z)
        }
        @inline(__always) func occludes(_ x: Int, _ y: Int, _ z: Int) -> Int {
            at(x, y, z).isOpaque ? 1 : 0
        }

        for y in 0..<CHUNK_H {
            for z in 0..<CHUNK_W {
                for x in 0..<CHUNK_W {
                    let b = c.get(x, y, z)
                    if b == .air { continue }
                    let raw = Int(b.rawValue)
                    for f in FACES {
                        let nx = x + f.normal.0, ny = y + f.normal.1, nz = z + f.normal.2
                        let n = at(nx, ny, nz)
                        let visible: Bool
                        switch b {
                        case .water: visible = n == .air || (!n.isOpaque && n != .water)
                        case .glass: visible = !n.isOpaque && n != .glass
                        case .leaves: visible = !n.isOpaque && n != .leaves
                        default: visible = !n.isOpaque
                        }
                        if !visible { continue }

                        let tile = f.kind == 0 ? tiles.top[raw] : (f.kind == 1 ? tiles.bottom[raw] : tiles.side[raw])
                        let tu = Float(tile % tiles.tilesPerRow) / tpr
                        let tv = Float(tile / tiles.tilesPerRow) / tpr
                        let span = 1 / tpr - inset * 2

                        // Water surface sits a little lower than a full block.
                        let waterTop = b == .water && at(x, y + 1, z) != .water

                        var verts: [(Float, Float, Float, Float, Float, Float)] = []
                        verts.reserveCapacity(4)
                        var aos: [Int] = []
                        for (ci, corner) in f.corners.enumerated() {
                            var ao = 3
                            if b != .water && b != .glass {
                                // Ambient occlusion from the three blocks touching this corner.
                                var axes: [(Int, Int, Int)] = []
                                if f.normal.0 == 0 { axes.append((corner.0 > 0.5 ? 1 : -1, 0, 0)) }
                                if f.normal.1 == 0 { axes.append((0, corner.1 > 0.5 ? 1 : -1, 0)) }
                                if f.normal.2 == 0 { axes.append((0, 0, corner.2 > 0.5 ? 1 : -1)) }
                                let a = axes[0], bb = axes[1]
                                let s1 = occludes(nx + a.0, ny + a.1, nz + a.2)
                                let s2 = occludes(nx + bb.0, ny + bb.1, nz + bb.2)
                                let cc = occludes(nx + a.0 + bb.0, ny + a.1 + bb.1, nz + a.2 + bb.2)
                                ao = (s1 == 1 && s2 == 1) ? 0 : 3 - (s1 + s2 + cc)
                            }
                            aos.append(ao)
                            var py = Float(y) + corner.1
                            if waterTop && corner.1 > 0.5 { py -= 0.12 }
                            let light = f.shade * (0.5 + Float(ao) * 0.1667)
                            let uv = f.uvs[ci]
                            verts.append((Float(ox + x) + corner.0, py, Float(oz + z) + corner.2,
                                          tu + inset + uv.0 * span, tv + inset + uv.1 * span, light))
                        }
                        let order = (aos[0] + aos[2] < aos[1] + aos[3]) ? [1, 2, 3, 1, 3, 0] : [0, 1, 2, 0, 2, 3]
                        if b.isTranslucent {
                            for i in order { let v = verts[i]; mesh.translucent.append(contentsOf: [v.0, v.1, v.2, v.3, v.4, v.5]) }
                        } else {
                            for i in order { let v = verts[i]; mesh.opaque.append(contentsOf: [v.0, v.1, v.2, v.3, v.4, v.5]) }
                        }
                    }
                }
            }
        }
        return mesh
    }
}
