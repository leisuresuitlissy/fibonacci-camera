import Metal
import CoreGraphics
import UIKit

/// Port of Android 1016 GlOffscreen + Art.render/finish: saved photos and lab renders through [LookRenderer] on a
/// private queue. The photo goes in as sRGB 8-bit (iPhone photos in Display P3 are converted, as Android's bitmaps
/// are sRGB), the finished picture comes back as an sRGB CGImage. Failures throw: a Look is never silently dropped.
final class PhotoRenderer {
    static let shared = PhotoRenderer()
    private let queue = DispatchQueue(label: "photo-render")
    private var looks: LookRenderer?
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Blocks until rendered. Photos over the GPU's texture limit are scaled down to fit (as GlOffscreen).
    func render(_ src0: CGImage, _ r: Recipe, finish: Bool = true) throws -> CGImage {
        try queue.sync { try renderNow(src0, r, finish: finish) }
    }

    /// Upright sRGB RGBA8 pixels of any CGImage.
    static func rgba(_ img: CGImage, width: Int? = nil, height: Int? = nil) -> (Data, Int, Int) {
        let w = width ?? img.width, h = height ?? img.height
        var data = Data(count: w * h * 4)
        data.withUnsafeMutableBytes { p in
            let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (data, w, h)
    }

    static func image(_ data: Data, _ w: Int, _ h: Int) -> CGImage {
        let prov = CGDataProvider(data: data as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: srgb,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    private func renderNow(_ src0: CGImage, _ r: Recipe, finish: Bool) throws -> CGImage {
        if r.mode == .OFF { return src0 }
        if looks == nil { looks = LookRenderer() }
        guard let lk = looks else { throw NSError(domain: "CrookedLight", code: 2, userInfo: [NSLocalizedDescriptionKey: "Metal is not available"]) }
        let maxTex = 16384
        let long = max(src0.width, src0.height)
        let k = long <= maxTex ? 1.0 : Double(maxTex) / Double(long)
        let (px, w, h) = PhotoRenderer.rgba(src0, width: Int(Double(src0.width) * k), height: Int(Double(src0.height) * k))
        let input = lk.target("photo", w, h, mips: r.mode == .TILT_SHIFT, shared: true)
        px.withUnsafeBytes { p in input.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: p.baseAddress!, bytesPerRow: w * 4) }
        guard let cmd = lk.queue.makeCommandBuffer() else { throw NSError(domain: "CrookedLight", code: 3) }
        let res = try lk.render(cmd, r.mode, r.values, r.seed, r.mask, input)
        // copy into a CPU-readable texture of the finished size (Art.finish: Plastic comes out square)
        let fin = finish ? Art.finishRect(w, h, r.mode) : CGRect(x: 0, y: 0, width: w, height: h)
        let ow = Int(fin.width), oh = Int(fin.height)
        let readD = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: LookRenderer.format, width: ow, height: oh, mipmapped: false)
        readD.storageMode = .shared; readD.usage = [.shaderRead]
        let read = lk.device.makeTexture(descriptor: readD)!
        if let b = cmd.makeBlitCommandEncoder() {
            b.copy(from: res, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: Int(fin.minX), y: Int(fin.minY), z: 0),
                   sourceSize: MTLSize(width: ow, height: oh, depth: 1), to: read, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
            b.endEncoding()
        }
        cmd.commit(); cmd.waitUntilCompleted()
        if let e = cmd.error { throw e }
        var out = Data(count: ow * oh * 4)
        out.withUnsafeMutableBytes { p in read.getBytes(p.baseAddress!, bytesPerRow: ow * 4, from: MTLRegionMake2D(0, 0, ow, oh), mipmapLevel: 0) }
        if w * h > 3_000_000 { lk.releaseTargets() }   // full-size photos: keep the pipelines, free the big textures
        return PhotoRenderer.image(out, ow, oh)
    }
}
