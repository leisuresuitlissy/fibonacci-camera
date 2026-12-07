import Metal
import CoreGraphics
import Foundation

/// Port of Android 1016 GlLooks: every Look on Metal from the app's own Look source and values (LookShaders.metal,
/// generated from the 1016 sources). One instance per thread that renders (the live view, the photo renderer),
/// like a GL context: it keeps its render targets and reuses them every frame.
///
///  - Every Look but Tilt Shift: its body in one pass (look_MODE).
///  - Tilt Shift: GL's structure: five blur levels (separable Gaussian on a mip-mapped copy, HWUI's radius-to-sigma
///    rule 0.57735 × radius + 0.5), TILT_COMPOSE's linear miniature ramp, then the GL grade (tilt_grade_gl).
/// Textures are RGBA8 without sRGB conversion, as GL's GL_RGBA8 targets: the maths runs on the stored sRGB values.
final class LookRenderer {
    static let format: MTLPixelFormat = .rgba8Unorm

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let library: MTLLibrary
    private var pipes: [String: MTLRenderPipelineState] = [:]
    private var targets: [String: MTLTexture] = [:]

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let d = device, let q = d.makeCommandQueue(), let lib = d.makeDefaultLibrary() else { return nil }
        self.device = d; queue = q; library = lib
    }

    func pipeline(_ fragment: String, format: MTLPixelFormat = LookRenderer.format) throws -> MTLRenderPipelineState {
        let key = "\(fragment)|\(format.rawValue)"
        if let p = pipes[key] { return p }
        let desc = MTLRenderPipelineDescriptor()
        guard let v = library.makeFunction(name: "vfull"), let f = library.makeFunction(name: fragment) else {
            throw NSError(domain: "CrookedLight", code: 1, userInfo: [NSLocalizedDescriptionKey: "no shader \(fragment)"])
        }
        desc.vertexFunction = v; desc.fragmentFunction = f
        desc.colorAttachments[0].pixelFormat = format
        let p = try device.makeRenderPipelineState(descriptor: desc)
        pipes[key] = p
        return p
    }

    /// A reusable render target, recreated only when its size changes.
    func target(_ key: String, _ w: Int, _ h: Int, mips: Bool = false, shared: Bool = false) -> MTLTexture {
        if let t = targets[key], t.width == w, t.height == h, (t.mipmapLevelCount > 1) == mips, (t.storageMode == .shared) == shared { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: LookRenderer.format, width: w, height: h, mipmapped: mips)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = shared ? .shared : .private
        let t = device.makeTexture(descriptor: d)!
        targets[key] = t
        return t
    }

    func releaseTargets() { targets.removeAll() }

    /// One full-screen pass into [dst].
    func pass(_ cmd: MTLCommandBuffer, _ fragment: String, _ dst: MTLTexture, textures: [MTLTexture], uniforms: [SIMD4<Float>]) throws {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = dst
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        enc.setRenderPipelineState(try pipeline(fragment, format: dst.pixelFormat))
        for (i, t) in textures.enumerated() { enc.setFragmentTexture(t, index: i) }
        var u = uniforms
        enc.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(dst.width), height: Double(dst.height), znear: 0, zfar: 1))
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// The same values GlLooks.lookUniforms gives the shaders (Art.setUniforms).
    static func lookUniforms(_ mode: ArtMode, _ raw: [Float], _ w: Int, _ h: Int, _ seed: Float, _ m: FocusMask, _ f: [Float], lyr: Float = 0) -> [SIMD4<Float>] {
        let v = Art.eff(mode, raw)
        return [
            SIMD4(f[0], f[1], f[2], f[3]),
            SIMD4(Float(w), Float(h), v[0], v[1]),
            SIMD4(v[2], v[3], v[6], v[8]),
            SIMD4(seed, v[5], lyr, 0),
            SIMD4(m.cx, m.cy, m.angle, Float(m.type)),
            SIMD4(m.size, m.feather, m.strength, 0),
        ]
    }

    /// Runs [mode] over [src] (upright, row 0 at the top) and returns the texture holding the result.
    /// [fr]: the frame the Look is measured against (org x, y, width, height in src pixels); nil = all of it.
    func render(_ cmd: MTLCommandBuffer, _ mode: ArtMode, _ raw: [Float], _ seed: Float, _ m: FocusMask, _ src: MTLTexture, fr: [Float]? = nil) throws -> MTLTexture {
        let w = src.width, h = src.height
        let f = fr ?? [0, 0, Float(w), Float(h)]
        switch mode {
        case .OFF: return src
        case .TILT_SHIFT: return try tilt(cmd, raw, seed, m, src, f)
        default:
            let out = target("out", w, h)
            try pass(cmd, "look_\(mode.rawValue)", out, textures: [src], uniforms: LookRenderer.lookUniforms(mode, raw, w, h, seed, m, f))
            return out
        }
    }

    private func tilt(_ cmd: MTLCommandBuffer, _ raw: [Float], _ seed: Float, _ m: FocusMask, _ src: MTLTexture, _ f: [Float]) throws -> MTLTexture {
        let mode = ArtMode.TILT_SHIFT
        let w = src.width, h = src.height
        let u = LookRenderer.lookUniforms(mode, raw, w, h, seed, m, f)
        let r = Art.tiltRadius(Art.eff(mode, raw), min(f[2], f[3]))
        let out = target("out", w, h)
        if r < 1 {   // TiltFx: no blur, just the grade
            try pass(cmd, "tilt_grade_gl", out, textures: [src], uniforms: u)
            return out
        }
        precondition(src.mipmapLevelCount > 1, "Tilt Shift needs a mip-mapped source")
        if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: src); b.endEncoding() }
        let maxLod = Int(floor(log(Double(max(w, h))) / log(2.0)))
        var levels: [MTLTexture] = []
        for (i, k) in [Float(0.0625), 0.125, 0.25, 0.5, 1].enumerated() {
            let sigma = 0.57735 * r * k + 0.5
            // work on a copy 2^lod smaller, keeping at least 2.5 px of sigma there
            let lod = max(0, min(maxLod - 2, Int(floor(log(Double(sigma) / 2.5) / log(2.0)))))
            let lw = max(1, w >> lod), lh = max(1, h >> lod)
            let s = sigma / Float(1 << lod)
            let taps = min(48, Int(ceil(3 * s)))
            let tmp = target("blurH\(i)", lw, lh), dst = target("blur\(i)", lw, lh)
            try pass(cmd, "gauss", tmp, textures: [src], uniforms: [SIMD4(1 / Float(lw), 0, Float(lw), Float(lh)), SIMD4(Float(lod), s, Float(taps), 0)])
            try pass(cmd, "gauss", dst, textures: [tmp], uniforms: [SIMD4(0, 1 / Float(lh), Float(lw), Float(lh)), SIMD4(0, s, Float(taps), 0)])
            levels.append(dst)
        }
        let comp = target("comp", w, h)
        try pass(cmd, "tilt_compose", comp, textures: [src] + levels, uniforms: u)
        try pass(cmd, "tilt_grade_gl", out, textures: [comp], uniforms: u)
        return out
    }
}
