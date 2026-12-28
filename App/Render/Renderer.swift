import MetalKit
import simd

struct Uniforms {
    var viewProj: simd_float4x4
    var camPos: SIMD4<Float>
    var fog: SIMD4<Float>        // start, end, underwater (0/1), unused
    var fogColor: SIMD4<Float>
}

private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct VIn { float3 pos [[attribute(0)]]; float2 uv [[attribute(1)]]; float light [[attribute(2)]]; };
struct VOut { float4 pos [[position]]; float2 uv; float light; float fog; };
struct U { float4x4 viewProj; float4 camPos; float4 fog; float4 fogColor; };

vertex VOut blockVertex(VIn in [[stage_in]], constant U& u [[buffer(1)]]) {
    VOut o;
    o.pos = u.viewProj * float4(in.pos, 1.0);
    o.uv = in.uv;
    o.light = in.light;
    float d = distance(in.pos.xz, u.camPos.xz);
    o.fog = clamp((d - u.fog.x) / (u.fog.y - u.fog.x), 0.0, 1.0);
    return o;
}

fragment float4 blockFragment(VOut in [[stage_in]], constant U& u [[buffer(1)]],
                              texture2d<float> tex [[texture(0)]], sampler s [[sampler(0)]]) {
    float4 c = tex.sample(s, in.uv);
    if (c.a < 0.1) discard_fragment();
    float3 rgb = c.rgb * in.light;
    if (u.fog.z > 0.5) rgb = mix(rgb, float3(0.05, 0.15, 0.45), 0.55);
    rgb = mix(rgb, u.fogColor.rgb * c.a, in.fog);
    return float4(rgb, c.a);
}

fragment float4 cutoutFragment(VOut in [[stage_in]], constant U& u [[buffer(1)]],
                               texture2d<float> tex [[texture(0)]], sampler s [[sampler(0)]]) {
    float4 c = tex.sample(s, in.uv);
    if (c.a < 0.5) discard_fragment();
    float3 rgb = c.rgb / max(c.a, 0.001) * in.light;
    if (u.fog.z > 0.5) rgb = mix(rgb, float3(0.05, 0.15, 0.45), 0.55);
    rgb = mix(rgb, u.fogColor.rgb, in.fog);
    return float4(rgb, 1.0);
}

struct LVOut { float4 pos [[position]]; };
vertex LVOut lineVertex(const device float3* p [[buffer(0)]], constant U& u [[buffer(1)]], uint vid [[vertex_id]]) {
    LVOut o; o.pos = u.viewProj * float4(p[vid], 1.0); return o;
}
fragment float4 lineFragment(LVOut in [[stage_in]]) { return float4(0.0, 0.0, 0.0, 0.8); }
"""

private final class GPUChunk {
    var opaque: MTLBuffer?
    var opaqueCount = 0
    var translucent: MTLBuffer?
    var translucentCount = 0
}

final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private var opaquePipe: MTLRenderPipelineState!
    private var translucentPipe: MTLRenderPipelineState!
    private var linePipe: MTLRenderPipelineState!
    private var depthWrite: MTLDepthStencilState!
    private var depthRead: MTLDepthStencilState!
    private var sampler: MTLSamplerState!
    private(set) var atlas: TextureAtlas
    private var gpuChunks: [ChunkPos: GPUChunk] = [:]

    /// Called every frame before drawing, with the frame time.
    var onUpdate: ((Double) -> Void)?
    var camera: () -> (eye: SIMD3<Float>, yaw: Float, pitch: Float) = { (.zero, 0, 0) }
    var underwater: () -> Bool = { false }
    var highlight: SIMD3<Int32>? = nil
    var renderDistance = 6
    private var lastTime = CACurrentMediaTime()
    private(set) var fps: Double = 60

    init?(view: MTKView) {
        guard let dev = view.device ?? MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else { return nil }
        device = dev
        queue = q
        atlas = TextureAtlas(device: dev)
        super.init()
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red: 0.53, green: 0.72, blue: 0.98, alpha: 1)
        do { try buildPipelines(view: view) } catch {
            Log.write("Pipeline error: \(error)")
            return nil
        }
    }

    private func buildPipelines(view: MTKView) throws {
        let lib = try device.makeLibrary(source: shaderSource, options: nil)
        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float3; vd.attributes[0].offset = 0; vd.attributes[0].bufferIndex = 0
        vd.attributes[1].format = .float2; vd.attributes[1].offset = 12; vd.attributes[1].bufferIndex = 0
        vd.attributes[2].format = .float; vd.attributes[2].offset = 20; vd.attributes[2].bufferIndex = 0
        vd.layouts[0].stride = 24

        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: "blockVertex")
        d.fragmentFunction = lib.makeFunction(name: "cutoutFragment")
        d.vertexDescriptor = vd
        d.colorAttachments[0].pixelFormat = view.colorPixelFormat
        d.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        opaquePipe = try device.makeRenderPipelineState(descriptor: d)

        d.fragmentFunction = lib.makeFunction(name: "blockFragment")
        let ca = d.colorAttachments[0]!
        ca.isBlendingEnabled = true
        ca.sourceRGBBlendFactor = .one              // atlas is premultiplied
        ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
        ca.sourceAlphaBlendFactor = .one
        ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        translucentPipe = try device.makeRenderPipelineState(descriptor: d)

        let l = MTLRenderPipelineDescriptor()
        l.vertexFunction = lib.makeFunction(name: "lineVertex")
        l.fragmentFunction = lib.makeFunction(name: "lineFragment")
        l.colorAttachments[0].pixelFormat = view.colorPixelFormat
        l.colorAttachments[0].isBlendingEnabled = true
        l.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        l.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        l.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        linePipe = try device.makeRenderPipelineState(descriptor: l)

        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .less
        ds.isDepthWriteEnabled = true
        depthWrite = device.makeDepthStencilState(descriptor: ds)
        ds.isDepthWriteEnabled = false
        depthRead = device.makeDepthStencilState(descriptor: ds)

        let sd = MTLSamplerDescriptor()
        sd.minFilter = .nearest; sd.magFilter = .nearest
        sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: sd)
    }

    func reloadAtlas() {
        atlas = TextureAtlas(device: device)
    }

    func upload(_ mesh: ChunkMesh, for p: ChunkPos) {
        let g = gpuChunks[p] ?? GPUChunk()
        g.opaqueCount = mesh.opaque.count / 6
        g.opaque = mesh.opaque.isEmpty ? nil :
            device.makeBuffer(bytes: mesh.opaque, length: mesh.opaque.count * 4, options: .storageModeShared)
        g.translucentCount = mesh.translucent.count / 6
        g.translucent = mesh.translucent.isEmpty ? nil :
            device.makeBuffer(bytes: mesh.translucent, length: mesh.translucent.count * 4, options: .storageModeShared)
        gpuChunks[p] = g
    }

    func remove(_ p: ChunkPos) { gpuChunks[p] = nil }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = min(0.1, now - lastTime)
        lastTime = now
        fps = fps * 0.95 + (dt > 0 ? 1 / dt : 60) * 0.05
        onUpdate?(dt)

        guard let rpd = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer() else { return }
        let under = underwater()
        let sky = under ? SIMD4<Float>(0.08, 0.2, 0.5, 1) : SIMD4<Float>(0.53, 0.72, 0.98, 1)
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: Double(sky.x), green: Double(sky.y), blue: Double(sky.z), alpha: 1)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        let cam = camera()
        let aspect = Float(view.drawableSize.width / max(1, view.drawableSize.height))
        let far = Float(renderDistance * CHUNK_W)
        let proj = Matrix.perspective(fovY: 70 * .pi / 180, aspect: aspect, near: 0.05, far: far + 32)
        let viewM = Matrix.rotationX(-cam.pitch) * Matrix.rotationY(-cam.yaw) * Matrix.translation(-cam.eye)
        var u = Uniforms(viewProj: proj * viewM, camPos: SIMD4(cam.eye, 1),
                         fog: SIMD4(under ? 2 : far * 0.6, under ? 24 : far, under ? 1 : 0, 0), fogColor: sky)

        enc.setCullMode(.none)
        enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        enc.setFragmentTexture(atlas.texture, index: 0)
        enc.setFragmentSamplerState(sampler, index: 0)

        enc.setRenderPipelineState(opaquePipe)
        enc.setDepthStencilState(depthWrite)
        for g in gpuChunks.values where g.opaqueCount > 0 {
            enc.setVertexBuffer(g.opaque, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: g.opaqueCount)
        }

        if let h = highlight {
            let e: Float = 0.002
            let lo = SIMD3<Float>(Float(h.x) - e, Float(h.y) - e, Float(h.z) - e)
            let hi = lo + SIMD3<Float>(repeating: 1 + 2 * e)
            let c = [SIMD3(lo.x, lo.y, lo.z), SIMD3(hi.x, lo.y, lo.z), SIMD3(hi.x, lo.y, hi.z), SIMD3(lo.x, lo.y, hi.z),
                     SIMD3(lo.x, hi.y, lo.z), SIMD3(hi.x, hi.y, lo.z), SIMD3(hi.x, hi.y, hi.z), SIMD3(lo.x, hi.y, hi.z)]
            let edges = [0, 1, 1, 2, 2, 3, 3, 0, 4, 5, 5, 6, 6, 7, 7, 4, 0, 4, 1, 5, 2, 6, 3, 7]
            var pts: [Float] = []
            for i in edges { pts.append(contentsOf: [c[i].x, c[i].y, c[i].z, 0]) }   // float3 is 16 bytes in Metal
            enc.setRenderPipelineState(linePipe)
            enc.setVertexBytes(pts, length: pts.count * 4, index: 0)
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: edges.count)
        }

        enc.setRenderPipelineState(translucentPipe)
        enc.setDepthStencilState(depthRead)
        for g in gpuChunks.values where g.translucentCount > 0 {
            enc.setVertexBuffer(g.translucent, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: g.translucentCount)
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

enum Matrix {
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let y = 1 / tan(fovY * 0.5)
        let x = y / aspect
        let z = far / (near - far)
        return simd_float4x4(columns: (SIMD4(x, 0, 0, 0), SIMD4(0, y, 0, 0),
                                       SIMD4(0, 0, z, -1), SIMD4(0, 0, z * near, 0)))
    }
    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(t, 1)
        return m
    }
    static func rotationX(_ a: Float) -> simd_float4x4 {
        let c = cos(a), s = sin(a)
        return simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, c, s, 0), SIMD4(0, -s, c, 0), SIMD4(0, 0, 0, 1)))
    }
    static func rotationY(_ a: Float) -> simd_float4x4 {
        let c = cos(a), s = sin(a)
        return simd_float4x4(columns: (SIMD4(c, 0, -s, 0), SIMD4(0, 1, 0, 0), SIMD4(s, 0, c, 0), SIMD4(0, 0, 0, 1)))
    }
}
