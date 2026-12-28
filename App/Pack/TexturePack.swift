import UIKit
import Metal

/// Where block textures come from: Onyx's own built-in art, or textures the player
/// imported from their own Minecraft Java client .jar (or any Java resource pack .zip).
/// Onyx never ships or downloads Mojang's files; the player brings their own copy.
enum TexturePack {
    static let blockPrefix = "assets/minecraft/textures/block/"
    /// Fewer than this many block textures means the file isn't a usable jar / pack.
    static let minimumTextures = 15

    static var importedDir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Packs/Imported", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Onyx needs the player's own Minecraft Java files before it can start.
    static var isReady: Bool {
        let fm = FileManager.default
        let n = Block.allTextureKeys.filter { fm.fileExists(atPath: importedDir.appendingPathComponent($0 + ".png").path) }.count
        return n >= minimumTextures
    }

    static var importedName: String {
        UserDefaults.standard.string(forKey: "importedPackName") ?? "Minecraft Java"
    }

    enum ImportError: LocalizedError {
        case tooFew(Int)
        var errorDescription: String? {
            switch self {
            case .tooFew(let n):
                return "Only \(n) block textures were in that file. Pick your Minecraft Java client .jar (.minecraft/versions/<version>/<version>.jar) or a Java resource pack."
            }
        }
    }

    /// Pulls the block textures Onyx uses out of the player's .jar / .zip.
    /// Nothing is written unless the file has enough of them, so a bad pick can't break a working setup.
    @discardableResult
    static func importPack(from url: URL) throws -> Int {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let zip = try ZipReader(url: url)
        var found: [String: Data] = [:]
        for key in Block.allTextureKeys {
            if let png = try zip.read(blockPrefix + key + ".png") { found[key] = png }
        }
        guard found.count >= minimumTextures else { throw ImportError.tooFew(found.count) }
        try? FileManager.default.removeItem(at: importedDir)
        for (key, png) in found {
            try png.write(to: importedDir.appendingPathComponent(key + ".png"), options: .atomic)
        }
        // Title screen pieces (logo, font, buttons, panorama, splashes), if the file has them.
        var gui = 0
        for (path, file) in GUIFiles.wanted {
            if let d = try? zip.read(path) { try? d.write(to: GUIFiles.dir.appendingPathComponent(file), options: .atomic); gui += 1 }
        }
        Log.write("Title screen files found: \(gui) of \(GUIFiles.wanted.count)")
        // Client jars carry version.json with the game version's name.
        var name = url.deletingPathExtension().lastPathComponent
        if let v = try? zip.read("version.json"),
           let j = try? JSONSerialization.jsonObject(with: v) as? [String: Any], let n = j["name"] as? String {
            name = "Minecraft Java \(n)"
        }
        UserDefaults.standard.set(name, forKey: "importedPackName")
        Log.write("Imported \(found.count) textures from \(url.lastPathComponent) (\(name))")
        return found.count
    }

    static func deleteImported() {
        try? FileManager.default.removeItem(at: importedDir)
    }

    /// Java Edition stores these in grey and colours them by biome; Onyx uses fixed colours.
    static let javaTints: [String: (Float, Float, Float)] = [
        "grass_block_top": (0x79 / 255.0, 0xC0 / 255.0, 0x5A / 255.0),
        "oak_leaves": (0x5D / 255.0, 0xA8 / 255.0, 0x32 / 255.0),
        "water_still": (0x3F / 255.0, 0x76 / 255.0, 0xE4 / 255.0),
    ]
}

/// One texture holding every block face, plus the lookup table for the mesher.
final class TextureAtlas {
    let texture: MTLTexture
    let tiles: TileTable
    let tileSize: Int
    private let pixels: [UInt8]
    private let atlasSize: Int
    private var keyToTile: [String: Int] = [:]

    init(device: MTLDevice) {
        let keys = Block.allTextureKeys
        var keyMap: [String: Int] = [:]
        // Every face comes from the player's own imported Minecraft Java files.
        var images: [String: CGImage] = [:]
        for k in keys {
            if let img = UIImage(contentsOfFile: TexturePack.importedDir.appendingPathComponent(k + ".png").path)?.cgImage {
                images[k] = img
            }
        }
        // Tile size follows the pack's resolution (16 for vanilla, up to 64).
        var ts = 16
        for img in images.values { ts = max(ts, min(64, img.width)) }
        tileSize = ts
        let perRow = 16
        let aSize = ts * perRow
        atlasSize = aSize
        var buf = [UInt8](repeating: 0, count: aSize * aSize * 4)

        let cs = CGColorSpaceCreateDeviceRGB()
        for (i, k) in keys.enumerated() {
            keyMap[k] = i
            var tile = [UInt8](repeating: 0, count: ts * ts * 4)
            if let img = images[k] {
                // Animated textures are vertical strips: use the first square frame.
                let frame = img.cropping(to: CGRect(x: 0, y: 0, width: img.width, height: min(img.width, img.height))) ?? img
                tile.withUnsafeMutableBytes { raw in
                    let ctx = CGContext(data: raw.baseAddress, width: ts, height: ts, bitsPerComponent: 8,
                                        bytesPerRow: ts * 4, space: cs,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                    ctx.interpolationQuality = .none
                    ctx.draw(frame, in: CGRect(x: 0, y: 0, width: ts, height: ts))
                }
                if let t = TexturePack.javaTints[k] {
                    for p in stride(from: 0, to: tile.count, by: 4) {
                        tile[p] = UInt8(Float(tile[p]) * t.0)
                        tile[p + 1] = UInt8(Float(tile[p + 1]) * t.1)
                        tile[p + 2] = UInt8(Float(tile[p + 2]) * t.2)
                    }
                }
            } else {
                // Missing texture: magenta checker so it's obvious.
                for y in 0..<ts { for x in 0..<ts {
                    let p = (y * ts + x) * 4
                    let on = ((x / max(1, ts / 2)) + (y / max(1, ts / 2))) % 2 == 0
                    tile[p] = on ? 255 : 0; tile[p + 1] = 0; tile[p + 2] = on ? 255 : 0; tile[p + 3] = 255
                } }
            }
            let tx = (i % perRow) * ts, ty = (i / perRow) * ts
            for y in 0..<ts {
                let src = y * ts * 4
                let dst = ((ty + y) * aSize + tx) * 4
                buf.replaceSubrange(dst..<(dst + ts * 4), with: tile[src..<(src + ts * 4)])
            }
        }
        pixels = buf

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: aSize, height: aSize, mipmapped: false)
        desc.usage = .shaderRead
        let tex = device.makeTexture(descriptor: desc)!
        buf.withUnsafeBytes { raw in
            tex.replace(region: MTLRegionMake2D(0, 0, aSize, aSize), mipmapLevel: 0,
                            withBytes: raw.baseAddress!, bytesPerRow: aSize * 4)
        }

        var t = TileTable()
        t.tilesPerRow = perRow
        for b in Block.allCases where b != .air {
            let r = Int(b.rawValue)
            t.top[r] = keyMap[b.textures.top] ?? 0
            t.bottom[r] = keyMap[b.textures.bottom] ?? 0
            t.side[r] = keyMap[b.textures.side] ?? 0
        }
        texture = tex
        tiles = t
        keyToTile = keyMap
        Log.write("Atlas built: \(keys.count) textures, \(ts)px tiles, \(images.count) from \(TexturePack.importedName)")
    }

    /// Small picture of a block's side for the hotbar.
    func icon(for b: Block) -> UIImage? {
        guard let tile = keyToTile[b.textures.side] else { return nil }
        let ts = tileSize
        let tx = (tile % tiles.tilesPerRow) * ts, ty = (tile / tiles.tilesPerRow) * ts
        var out = [UInt8](repeating: 0, count: ts * ts * 4)
        for y in 0..<ts {
            let src = ((ty + y) * atlasSize + tx) * 4
            out.replaceSubrange((y * ts * 4)..<((y + 1) * ts * 4), with: pixels[src..<(src + ts * 4)])
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(out) as CFData),
              let cg = CGImage(width: ts, height: ts, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: ts * 4,
                               space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}
