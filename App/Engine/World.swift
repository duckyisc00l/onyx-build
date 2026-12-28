import Foundation

let CHUNK_W = 16
let CHUNK_H = 128
let SEA_LEVEL = 62

struct ChunkPos: Hashable {
    var x: Int
    var z: Int
}

final class Chunk {
    let pos: ChunkPos
    var blocks: [UInt8]
    /// True once the player changed something, so it gets saved.
    var modified = false
    /// Mesh needs rebuilding.
    var dirty = true

    init(pos: ChunkPos) {
        self.pos = pos
        blocks = [UInt8](repeating: 0, count: CHUNK_W * CHUNK_W * CHUNK_H)
    }

    @inline(__always) static func index(_ x: Int, _ y: Int, _ z: Int) -> Int {
        (y * CHUNK_W + z) * CHUNK_W + x
    }

    @inline(__always) func get(_ x: Int, _ y: Int, _ z: Int) -> Block {
        Block(rawValue: blocks[Chunk.index(x, y, z)]) ?? .air
    }

    @inline(__always) func set(_ x: Int, _ y: Int, _ z: Int, _ b: Block) {
        blocks[Chunk.index(x, y, z)] = b.rawValue
    }
}

@inline(__always) func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : (a - b + 1) / b }
@inline(__always) func floorMod(_ a: Int, _ b: Int) -> Int { let m = a % b; return m < 0 ? m + b : m }

/// The whole world: chunk storage, generation and saving.
final class World {
    let seed: UInt64
    private(set) var chunks: [ChunkPos: Chunk] = [:]
    private let heightNoise: Noise
    private let detailNoise: Noise
    private let biomeNoise: Noise
    private let caveNoise: Noise
    private let saveDir: URL

    init(seed: UInt64, saveDir: URL) {
        self.seed = seed
        self.saveDir = saveDir
        heightNoise = Noise(seed: seed)
        detailNoise = Noise(seed: seed &+ 1)
        biomeNoise = Noise(seed: seed &+ 2)
        caveNoise = Noise(seed: seed &+ 3)
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
    }

    // MARK: Block access (world coordinates)

    func block(_ x: Int, _ y: Int, _ z: Int) -> Block {
        if y < 0 { return .bedrock }
        if y >= CHUNK_H { return .air }
        guard let c = chunks[ChunkPos(x: floorDiv(x, CHUNK_W), z: floorDiv(z, CHUNK_W))] else { return .air }
        return c.get(floorMod(x, CHUNK_W), y, floorMod(z, CHUNK_W))
    }

    func isLoaded(_ x: Int, _ z: Int) -> Bool {
        chunks[ChunkPos(x: floorDiv(x, CHUNK_W), z: floorDiv(z, CHUNK_W))] != nil
    }

    func setBlock(_ x: Int, _ y: Int, _ z: Int, _ b: Block) {
        guard y >= 0, y < CHUNK_H else { return }
        let cp = ChunkPos(x: floorDiv(x, CHUNK_W), z: floorDiv(z, CHUNK_W))
        guard let c = chunks[cp] else { return }
        let lx = floorMod(x, CHUNK_W), lz = floorMod(z, CHUNK_W)
        c.set(lx, y, lz, b)
        c.modified = true
        c.dirty = true
        // Faces on chunk borders belong to the neighbour's mesh too.
        if lx == 0 { chunks[ChunkPos(x: cp.x - 1, z: cp.z)]?.dirty = true }
        if lx == CHUNK_W - 1 { chunks[ChunkPos(x: cp.x + 1, z: cp.z)]?.dirty = true }
        if lz == 0 { chunks[ChunkPos(x: cp.x, z: cp.z - 1)]?.dirty = true }
        if lz == CHUNK_W - 1 { chunks[ChunkPos(x: cp.x, z: cp.z + 1)]?.dirty = true }
    }

    /// Highest non-air block in a column (for spawning).
    func surfaceY(_ x: Int, _ z: Int) -> Int {
        for y in stride(from: CHUNK_H - 1, through: 0, by: -1) where block(x, y, z) != .air { return y }
        return 0
    }

    // MARK: Loading and unloading

    @discardableResult
    func loadChunk(_ p: ChunkPos) -> Chunk {
        if let c = chunks[p] { return c }
        let c = Chunk(pos: p)
        if let data = try? Data(contentsOf: fileURL(p)), data.count == c.blocks.count {
            c.blocks = [UInt8](data)
        } else {
            generate(c)
        }
        chunks[p] = c
        // Neighbours' border faces may now be hidden.
        for d in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
            chunks[ChunkPos(x: p.x + d.0, z: p.z + d.1)]?.dirty = true
        }
        return c
    }

    func unloadChunk(_ p: ChunkPos) {
        guard let c = chunks[p] else { return }
        if c.modified { save(c) }
        chunks[p] = nil
    }

    func saveAll() {
        for c in chunks.values where c.modified { save(c) }
    }

    private func save(_ c: Chunk) {
        try? Data(c.blocks).write(to: fileURL(c.pos), options: .atomic)
        c.modified = false
    }

    private func fileURL(_ p: ChunkPos) -> URL {
        saveDir.appendingPathComponent("c.\(p.x).\(p.z).bin")
    }

    // MARK: Terrain generation

    private enum Biome { case plains, forest, desert, snowy, mountains }

    private func biome(_ x: Int, _ z: Int) -> Biome {
        let t = biomeNoise.fbm2(Double(x) / 420, Double(z) / 420, octaves: 2)
        let h = biomeNoise.fbm2(Double(x) / 300 + 500, Double(z) / 300 + 500, octaves: 2)
        if t > 0.28 { return .desert }
        if t < -0.3 { return .snowy }
        if h > 0.3 { return .mountains }
        if h < -0.05 { return .forest }
        return .plains
    }

    func terrainHeight(_ x: Int, _ z: Int) -> Int {
        let fx = Double(x), fz = Double(z)
        let base = heightNoise.fbm2(fx / 160, fz / 160, octaves: 4)
        let detail = detailNoise.fbm2(fx / 40, fz / 40, octaves: 3)
        let mount = max(0, biomeNoise.fbm2(fx / 300 + 500, fz / 300 + 500, octaves: 2) - 0.2) * 90
        let h = 64.0 + base * 18 + detail * 4 + mount
        return max(4, min(CHUNK_H - 12, Int(h)))
    }

    private func generate(_ c: Chunk) {
        let ox = c.pos.x * CHUNK_W, oz = c.pos.z * CHUNK_W
        var heights = [Int](repeating: 0, count: CHUNK_W * CHUNK_W)
        var biomes = [Biome](repeating: .plains, count: CHUNK_W * CHUNK_W)

        for lz in 0..<CHUNK_W {
            for lx in 0..<CHUNK_W {
                let wx = ox + lx, wz = oz + lz
                let h = terrainHeight(wx, wz)
                let b = biome(wx, wz)
                heights[lz * CHUNK_W + lx] = h
                biomes[lz * CHUNK_W + lx] = b
                let beach = h <= SEA_LEVEL + 1
                for y in 0...max(h, SEA_LEVEL) {
                    var blk: Block
                    if y == 0 { blk = .bedrock }
                    else if y <= 3 && hash3(wx, y, wz, seed) % 3 == 0 { blk = .bedrock }
                    else if y > h { blk = .water }
                    else if y == h {
                        if beach || b == .desert { blk = .sand }
                        else if b == .snowy || (b == .mountains && h > 105) { blk = .snowGrass }
                        else if b == .mountains && h > 92 { blk = .stone }
                        else { blk = .grass }
                    } else if y > h - 4 {
                        blk = (beach || b == .desert) ? (y > h - 3 ? .sand : .sandstone) : .dirt
                        if b == .mountains && h > 92 { blk = .stone }
                    } else {
                        blk = .stone
                        let r = hash3(wx, y, wz, seed &+ 7) % 1000
                        if r < 9 && y < 80 { blk = .coalOre }
                        else if r < 13 && y < 50 { blk = .ironOre }
                        else if r < 20 { blk = .gravel }
                    }
                    c.set(lx, y, lz, blk)
                }
                // Caves: carve 3D noise worms below the surface (never under water).
                if h > SEA_LEVEL + 2 {
                    for y in 5..<(h - 3) {
                        let n = caveNoise.noise3(Double(wx) / 22, Double(y) / 14, Double(wz) / 22)
                        let n2 = caveNoise.noise3(Double(wx) / 22 + 100, Double(y) / 14, Double(wz) / 22 + 100)
                        if abs(n) < 0.07 && abs(n2) < 0.07 { c.set(lx, y, lz, .air) }
                    }
                }
            }
        }

        // Trees, kept inside the chunk so they never get cut at borders.
        for lz in 2..<(CHUNK_W - 2) {
            for lx in 2..<(CHUNK_W - 2) {
                let i = lz * CHUNK_W + lx
                let h = heights[i]
                guard c.get(lx, h, lz) == .grass else { continue }
                let wx = ox + lx, wz = oz + lz
                let chance: UInt64 = biomes[i] == .forest ? 18 : (biomes[i] == .plains ? 140 : 0)
                guard chance > 0, hash3(wx, 0, wz, seed &+ 11) % chance == 0 else { continue }
                let trunk = 4 + Int(hash3(wx, 1, wz, seed) % 3)
                guard h + trunk + 3 < CHUNK_H else { continue }
                c.set(lx, h, lz, .dirt)
                for dy in 1...trunk { c.set(lx, h + dy, lz, .log) }
                let top = h + trunk
                for dy in -2...1 {
                    let r = dy >= 0 ? 1 : 2
                    for dz in -r...r {
                        for dx in -r...r {
                            if abs(dx) == r && abs(dz) == r && (dy == 1 || hash3(wx + dx, top + dy, wz + dz, seed) % 2 == 0) { continue }
                            if c.get(lx + dx, top + dy, lz + dz) == .air { c.set(lx + dx, top + dy, lz + dz, .leaves) }
                        }
                    }
                }
                c.set(lx, top + 1, lz, .leaves)
            }
        }
        // Desert: the odd sandstone pillar so it isn't flat nothing.
        for lz in 0..<CHUNK_W {
            for lx in 0..<CHUNK_W {
                let i = lz * CHUNK_W + lx
                guard biomes[i] == .desert, heights[i] > SEA_LEVEL + 1,
                      hash3(ox + lx, 3, oz + lz, seed) % 900 == 0 else { continue }
                for dy in 1...3 where heights[i] + dy < CHUNK_H { c.set(lx, heights[i] + dy, lz, .sandstone) }
            }
        }
    }
}
