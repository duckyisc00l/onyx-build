import Foundation

/// Seeded Perlin noise (2D and 3D) with fractal helpers.
struct Noise {
    private var perm = [Int](repeating: 0, count: 512)

    init(seed: UInt64) {
        var p = Array(0..<256)
        var s = seed &+ 0x9E3779B97F4A7C15
        for i in stride(from: 255, to: 0, by: -1) {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            let j = Int((s >> 33) % UInt64(i + 1))
            p.swapAt(i, j)
        }
        for i in 0..<512 { perm[i] = p[i & 255] }
    }

    @inline(__always) private func fade(_ t: Double) -> Double { t * t * t * (t * (t * 6 - 15) + 10) }
    @inline(__always) private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    @inline(__always) private func grad2(_ h: Int, _ x: Double, _ y: Double) -> Double {
        switch h & 7 {
        case 0: return x + y
        case 1: return -x + y
        case 2: return x - y
        case 3: return -x - y
        case 4: return x
        case 5: return -x
        case 6: return y
        default: return -y
        }
    }

    @inline(__always) private func grad3(_ h: Int, _ x: Double, _ y: Double, _ z: Double) -> Double {
        let hh = h & 15
        let u = hh < 8 ? x : y
        let v = hh < 4 ? y : (hh == 12 || hh == 14 ? x : z)
        return ((hh & 1) == 0 ? u : -u) + ((hh & 2) == 0 ? v : -v)
    }

    func noise2(_ x: Double, _ y: Double) -> Double {
        let xf = floor(x), yf = floor(y)
        let X = Int(xf) & 255, Y = Int(yf) & 255
        let x0 = x - xf, y0 = y - yf
        let u = fade(x0), v = fade(y0)
        let aa = perm[perm[X] + Y], ab = perm[perm[X] + Y + 1]
        let ba = perm[perm[X + 1] + Y], bb = perm[perm[X + 1] + Y + 1]
        return lerp(lerp(grad2(aa, x0, y0), grad2(ba, x0 - 1, y0), u),
                    lerp(grad2(ab, x0, y0 - 1), grad2(bb, x0 - 1, y0 - 1), u), v) * 0.7
    }

    func noise3(_ x: Double, _ y: Double, _ z: Double) -> Double {
        let xf = floor(x), yf = floor(y), zf = floor(z)
        let X = Int(xf) & 255, Y = Int(yf) & 255, Z = Int(zf) & 255
        let x0 = x - xf, y0 = y - yf, z0 = z - zf
        let u = fade(x0), v = fade(y0), w = fade(z0)
        let A = perm[X] + Y, AA = perm[A] + Z, AB = perm[A + 1] + Z
        let B = perm[X + 1] + Y, BA = perm[B] + Z, BB = perm[B + 1] + Z
        return lerp(
            lerp(lerp(grad3(perm[AA], x0, y0, z0), grad3(perm[BA], x0 - 1, y0, z0), u),
                 lerp(grad3(perm[AB], x0, y0 - 1, z0), grad3(perm[BB], x0 - 1, y0 - 1, z0), u), v),
            lerp(lerp(grad3(perm[AA + 1], x0, y0, z0 - 1), grad3(perm[BA + 1], x0 - 1, y0, z0 - 1), u),
                 lerp(grad3(perm[AB + 1], x0, y0 - 1, z0 - 1), grad3(perm[BB + 1], x0 - 1, y0 - 1, z0 - 1), u), v), w)
    }

    /// Fractal 2D noise, roughly -1...1.
    func fbm2(_ x: Double, _ y: Double, octaves: Int, lacunarity: Double = 2, gain: Double = 0.5) -> Double {
        var sum = 0.0, amp = 1.0, freq = 1.0, norm = 0.0
        for _ in 0..<octaves {
            sum += noise2(x * freq, y * freq) * amp
            norm += amp; amp *= gain; freq *= lacunarity
        }
        return sum / norm
    }
}

/// Cheap deterministic hash for per-column decisions (trees, ores).
@inline(__always) func hash3(_ x: Int, _ y: Int, _ z: Int, _ seed: UInt64) -> UInt64 {
    var h = seed ^ (UInt64(bitPattern: Int64(x)) &* 0x9E3779B97F4A7C15)
    h ^= UInt64(bitPattern: Int64(y)) &* 0xC2B2AE3D27D4EB4F
    h ^= UInt64(bitPattern: Int64(z)) &* 0x165667B19E3779F9
    h ^= h >> 31; h = h &* 0xBF58476D1CE4E5B9; h ^= h >> 27
    return h
}
