import UIKit
import Metal
import QuartzCore
import CoreVideo

/// Port of Android 1016 GlPreview: the viewfinder's picture and Look. Every camera frame is drawn upright into a
/// texture the size of the viewfinder frame on screen (in pixels), the Look runs over it through [LookRenderer]
/// (measured against that whole frame, as the Android preview effect does) and the result fills this view.
/// The view sits exactly on the viewfinder frame; guides and controls are drawn by other views on top.
final class LiveView: UIView {
    struct Params {
        var mode: ArtMode = .OFF
        var raw: [Float] = ArtMode.OFF.defaults
        var seed: Float = 0
        var mask = FocusMask()
        var mirror = false
        var ghost: MTLTexture? = nil
        var blend: Int = 1
        var strength: Float = 0.6
    }

    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metal: CAMetalLayer { layer as! CAMetalLayer }
    private let renderQueue = DispatchQueue(label: "live-render")
    private let looks: LookRenderer?
    private var textureCache: CVMetalTextureCache?
    private let lock = NSLock()
    private var _params = Params()
    private var lastFrame: MTLTexture?
    private var drawableSize = CGSize.zero
    private var inFlight = DispatchSemaphore(value: 2)
    /// Called once when a Look can't run on this phone's graphics (never a silent fallback).
    var onLookError: ((ArtMode, String) -> Void)?
    private var broken = Set<ArtMode>()

    var params: Params {
        get { lock.lock(); defer { lock.unlock() }; return _params }
        set { lock.lock(); _params = newValue; lock.unlock(); renderQueue.async { [weak self] in self?.draw() } }
    }

    var device: MTLDevice? { looks?.device }

    override init(frame: CGRect) {
        looks = LookRenderer()
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        if let d = looks?.device {
            metal.device = d
            metal.pixelFormat = .bgra8Unorm          // no sRGB conversion: the values are shown as they are, like GL's window
            metal.colorspace = PhotoRenderer.srgb
            metal.framebufferOnly = true
            CVMetalTextureCacheCreate(nil, nil, d, nil, &textureCache)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = window?.screen.scale ?? UIScreen.main.scale
        contentScaleFactor = s
        let sz = CGSize(width: (bounds.width * s).rounded(), height: (bounds.height * s).rounded())
        metal.drawableSize = sz
        renderQueue.async { [weak self] in self?.drawableSize = sz; self?.draw() }
    }

    /// A camera frame (BGRA, upright portrait from the capture connection).
    func enqueue(_ pixelBuffer: CVPixelBuffer) {
        guard let cache = textureCache else { return }
        let w = CVPixelBufferGetWidth(pixelBuffer), h = CVPixelBufferGetHeight(pixelBuffer)
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixelBuffer, nil, .bgra8Unorm, w, h, 0, &cvTex)
        guard let t = cvTex, let tex = CVMetalTextureGetTexture(t) else { return }
        renderQueue.async { [weak self] in
            _ = t   // keep the CVMetalTexture alive while its texture is used
            self?.lastFrame = tex
            self?.draw()
        }
    }

    /// A still picture as the camera feed (Simulator / CI: there is no camera there).
    func enqueue(still tex: MTLTexture) {
        renderQueue.async { [weak self] in self?.lastFrame = tex; self?.draw() }
    }

    /// One frame on the render queue: camera pass, Look, blit to the screen.
    private func draw() {
        guard let lk = looks, let cam = lastFrame, drawableSize.width > 0 else { return }
        let p = params
        let fw = Int(drawableSize.width), fh = Int(drawableSize.height)
        guard inFlight.wait(timeout: .now() + 0.05) == .success else { return }
        guard let drawable = metal.nextDrawable(), let cmd = lk.queue.makeCommandBuffer() else { inFlight.signal(); return }
        cmd.addCompletedHandler { [weak self] _ in self?.inFlight.signal() }
        do {
            let isTilt = p.mode == .TILT_SHIFT
            let camTex = lk.target("cam", fw, fh, mips: isTilt)
            // the camera frame scaled to cover the viewfinder frame and centred (both are 3:4, so normally exact)
            let s = max(Float(fw) / Float(cam.width), Float(fh) / Float(cam.height))
            let sx = Float(fw) / (s * Float(cam.width)), sy = Float(fh) / (s * Float(cam.height))
            var gx = SIMD4<Float>(1, 1, 0, 0)
            if let g = p.ghost {
                let gs = max(Float(fw) / Float(g.width), Float(fh) / Float(g.height))
                let a = Float(fw) / (gs * Float(g.width)), b = Float(fh) / (gs * Float(g.height))
                gx = SIMD4(a, b, 0.5 - 0.5 * a, 0.5 - 0.5 * b)
            }
            try lk.pass(cmd, "camera_frag", camTex, textures: [cam, p.ghost ?? cam], uniforms: [
                SIMD4(sx, sy, 0.5 - 0.5 * sx, 0.5 - 0.5 * sy), SIMD4(Float(fw), Float(fh), p.mirror ? 1 : 0, 0),
                gx, SIMD4(p.ghost != nil ? 1 : 0, Float(p.blend), p.strength, 0)])
            var res = camTex
            if p.mode != .OFF && !broken.contains(p.mode) {
                do { res = try lk.render(cmd, p.mode, p.raw, p.seed, p.mask, camTex) }
                catch {
                    broken.insert(p.mode)
                    let m = p.mode
                    DispatchQueue.main.async { self.onLookError?(m, error.localizedDescription) }
                }
            }
            try lk.pass(cmd, "blit_frag", drawable.texture, textures: [res], uniforms: [SIMD4(Float(fw), Float(fh), 0, 0)])
        } catch {
            NSLog("CL LIVE FAILED \(error)")
        }
        cmd.present(drawable)
        cmd.commit()
    }
}
