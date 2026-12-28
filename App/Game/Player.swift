import Foundation
import simd

struct RayHit {
    var x: Int, y: Int, z: Int          // block that was hit
    var nx: Int, ny: Int, nz: Int       // face normal (where a new block goes)
}

final class Player {
    var pos = SIMD3<Double>(0, 90, 0)    // feet
    var vel = SIMD3<Double>(0, 0, 0)
    var yaw: Double = 0                  // radians, 0 looks toward -Z
    var pitch: Double = 0
    var onGround = false
    var flying = false
    var inWater = false

    let width = 0.6, height = 1.8, eye = 1.62

    var eyePos: SIMD3<Double> { pos + SIMD3(0, eye, 0) }

    var look: SIMD3<Double> {
        SIMD3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
    }

    /// move: x = strafe right, y = forward (both -1...1).
    func update(dt: Double, move: SIMD2<Double>, jump: Bool, down: Bool, world: World) {
        let fwd = SIMD3(-sin(yaw), 0, -cos(yaw))
        let right = SIMD3(cos(yaw), 0, -sin(yaw))
        var wish = fwd * move.y + right * move.x
        if simd_length(wish) > 1 { wish = simd_normalize(wish) }

        let headBlock = world.block(Int(floor(pos.x)), Int(floor(pos.y + 0.4)), Int(floor(pos.z)))
        inWater = headBlock == .water

        if flying {
            let speed = 10.9
            vel.x = wish.x * speed
            vel.z = wish.z * speed
            vel.y = jump ? 8 : (down ? -8 : 0)
        } else {
            let speed = inWater ? 2.2 : 4.3
            // Quick acceleration, so touch controls feel snappy but not jittery.
            let k = min(1, dt * (onGround ? 14 : (inWater ? 6 : 3)))
            vel.x += (wish.x * speed - vel.x) * k
            vel.z += (wish.z * speed - vel.z) * k
            if inWater {
                vel.y -= 10 * dt
                vel.y = max(vel.y, -2.5)
                if jump { vel.y = 3.2 }
            } else {
                vel.y -= 32 * dt
                vel.y = max(vel.y, -60)
                if jump && onGround { vel.y = 9.2 }
            }
        }

        // Don't fall into chunks that haven't loaded yet.
        if !world.isLoaded(Int(floor(pos.x)), Int(floor(pos.z))) { vel = .zero; return }

        onGround = false
        moveAxis(1, vel.y * dt, world)
        moveAxis(0, vel.x * dt, world)
        moveAxis(2, vel.z * dt, world)
        if pos.y < -20 { pos.y = Double(world.surfaceY(Int(pos.x), Int(pos.z)) + 2); vel = .zero }
    }

    private func moveAxis(_ axis: Int, _ amount: Double, _ world: World) {
        if amount == 0 { return }
        var p = pos
        p[axis] += amount
        if collides(at: p, world) {
            // Step back to the block edge.
            if axis == 1 {
                if amount < 0 { p.y = floor(pos.y + amount) + 1; onGround = true; if flying { flying = false } }
                else { p.y = floor(pos.y + height + amount) - height - 0.001 }
                vel.y = 0
                if collides(at: p, world) { return }
            } else {
                let half = width / 2
                if amount > 0 { p[axis] = floor(pos[axis] + half + amount) - half - 0.001 }
                else { p[axis] = floor(pos[axis] - half + amount) + 1 + half + 0.001 }
                vel[axis] = 0
                if collides(at: p, world) { return }
            }
        }
        pos = p
    }

    private func collides(at p: SIMD3<Double>, _ world: World) -> Bool {
        let half = width / 2
        let x0 = Int(floor(p.x - half)), x1 = Int(floor(p.x + half))
        let y0 = Int(floor(p.y)), y1 = Int(floor(p.y + height))
        let z0 = Int(floor(p.z - half)), z1 = Int(floor(p.z + half))
        for y in y0...y1 { for z in z0...z1 { for x in x0...x1 where world.block(x, y, z).isSolid { return true } } }
        return false
    }

    /// Would a block at (x,y,z) overlap the player?
    func overlaps(_ x: Int, _ y: Int, _ z: Int) -> Bool {
        let half = width / 2
        return Double(x) < pos.x + half && Double(x + 1) > pos.x - half &&
               Double(y) < pos.y + height && Double(y + 1) > pos.y &&
               Double(z) < pos.z + half && Double(z + 1) > pos.z - half
    }

    /// Voxel ray cast (Amanatides & Woo) from the eye along the look direction.
    func raycast(world: World, reach: Double = 5) -> RayHit? {
        let o = eyePos, d = look
        var x = Int(floor(o.x)), y = Int(floor(o.y)), z = Int(floor(o.z))
        let sx = d.x > 0 ? 1 : -1, sy = d.y > 0 ? 1 : -1, sz = d.z > 0 ? 1 : -1
        func tMax(_ o: Double, _ d: Double, _ c: Int) -> Double {
            if d == 0 { return .infinity }
            let edge = d > 0 ? Double(c + 1) : Double(c)
            return (edge - o) / d
        }
        var tx = tMax(o.x, d.x, x), ty = tMax(o.y, d.y, y), tz = tMax(o.z, d.z, z)
        let dx = d.x == 0 ? Double.infinity : abs(1 / d.x)
        let dy = d.y == 0 ? Double.infinity : abs(1 / d.y)
        let dz = d.z == 0 ? Double.infinity : abs(1 / d.z)
        var n = (0, 0, 0)
        var t = 0.0
        while t <= reach {
            let b = world.block(x, y, z)
            if b != .air && b != .water { return RayHit(x: x, y: y, z: z, nx: n.0, ny: n.1, nz: n.2) }
            if tx < ty && tx < tz { x += sx; t = tx; tx += dx; n = (-sx, 0, 0) }
            else if ty < tz { y += sy; t = ty; ty += dy; n = (0, -sy, 0) }
            else { z += sz; t = tz; tz += dz; n = (0, 0, -sz) }
        }
        return nil
    }
}
