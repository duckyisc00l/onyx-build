import Foundation

/// Every block in Onyx. Raw values are what's stored in chunks and saves, so only ever append.
enum Block: UInt8, CaseIterable {
    case air = 0
    case grass, dirt, stone, sand, water, log, leaves, planks, cobblestone
    case bedrock, glass, coalOre, ironOre, snowGrass, gravel, snow, sandstone, bricks

    /// Blocks you can walk into / see through for collision.
    var isSolid: Bool {
        switch self {
        case .air, .water: return false
        default: return true
        }
    }

    /// Fully covers its neighbours' faces (used for face culling).
    var isOpaque: Bool {
        switch self {
        case .air, .water, .glass, .leaves: return false
        default: return true
        }
    }

    /// Drawn in the blended pass.
    var isTranslucent: Bool { self == .water || self == .glass }

    var displayName: String {
        switch self {
        case .air: return "Air"
        case .grass: return "Grass"
        case .dirt: return "Dirt"
        case .stone: return "Stone"
        case .sand: return "Sand"
        case .water: return "Water"
        case .log: return "Log"
        case .leaves: return "Leaves"
        case .planks: return "Planks"
        case .cobblestone: return "Cobblestone"
        case .bedrock: return "Bedrock"
        case .glass: return "Glass"
        case .coalOre: return "Coal Ore"
        case .ironOre: return "Iron Ore"
        case .snowGrass: return "Snowy Grass"
        case .gravel: return "Gravel"
        case .snow: return "Snow"
        case .sandstone: return "Sandstone"
        case .bricks: return "Bricks"
        }
    }

    /// Texture keys for (top, bottom, side). Keys match the file names used by
    /// Java Edition resource packs (assets/minecraft/textures/block/<key>.png),
    /// so a pack or client jar the player imports drops straight in.
    var textures: (top: String, bottom: String, side: String) {
        switch self {
        case .air: return ("", "", "")
        case .grass: return ("grass_block_top", "dirt", "grass_block_side")
        case .dirt: return ("dirt", "dirt", "dirt")
        case .stone: return ("stone", "stone", "stone")
        case .sand: return ("sand", "sand", "sand")
        case .water: return ("water_still", "water_still", "water_still")
        case .log: return ("oak_log_top", "oak_log_top", "oak_log")
        case .leaves: return ("oak_leaves", "oak_leaves", "oak_leaves")
        case .planks: return ("oak_planks", "oak_planks", "oak_planks")
        case .cobblestone: return ("cobblestone", "cobblestone", "cobblestone")
        case .bedrock: return ("bedrock", "bedrock", "bedrock")
        case .glass: return ("glass", "glass", "glass")
        case .coalOre: return ("coal_ore", "coal_ore", "coal_ore")
        case .ironOre: return ("iron_ore", "iron_ore", "iron_ore")
        case .snowGrass: return ("snow", "dirt", "grass_block_snow")
        case .gravel: return ("gravel", "gravel", "gravel")
        case .snow: return ("snow", "snow", "snow")
        case .sandstone: return ("sandstone_top", "sandstone_bottom", "sandstone")
        case .bricks: return ("bricks", "bricks", "bricks")
        }
    }

    /// Blocks the player can pick in the hotbar.
    static let placeable: [Block] = [.grass, .dirt, .stone, .cobblestone, .planks, .log, .leaves, .glass, .sand, .sandstone, .bricks, .gravel, .snow]

    /// Every texture key used anywhere.
    static var allTextureKeys: [String] {
        var seen = Set<String>(); var out: [String] = []
        for b in Block.allCases where b != .air {
            for k in [b.textures.top, b.textures.bottom, b.textures.side] where !seen.contains(k) {
                seen.insert(k); out.append(k)
            }
        }
        return out
    }
}
