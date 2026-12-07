import Foundation
import CoreGraphics

// Port of Android 1016 Art.kt (ArtMode, LookControl, FocusMask, Focus, Recipe, Art state). Names, values and
// maths are kept as in the Kotlin so the two can be read side by side.

struct LookControl {
    let label: String
    /// The value the slider edits, or -1 for a choice-only control.
    let slot: Int
    /// Choices kept in values[5] (shown above the slider when both exist).
    var choices: Bool = false
    /// Shown as degrees (Tilt Shift's angle) instead of 0..100.
    var degrees: Bool = false
}

private func c(_ label: String, _ slot: Int, choices: Bool = false, degrees: Bool = false) -> LookControl {
    LookControl(label: label, slot: slot, choices: choices, degrees: degrees)
}
private let INTENSITY = c("Intensity", 0)
private let DEPTH = c("Depth", 4)
/// The shared vignette, on every Look (slot 8).
private let VIGNETTE = c("Vignette", 8)
/// What Vignette at 50% renders as.
private let VIG_50: Float = 0.45
/// What Depth at 50% renders as.
private let DEPTH_50: Float = 0.25

enum ArtMode: String, CaseIterable {
    case OFF, TILT_SHIFT, HOLGA, PINHOLE, GRAINY_FILM, CROSS_PROCESS, DREAM_LENS, INFRARED, CYANOTYPE, BLEACH_BYPASS,
         KINO, EXPIRED, REDSCALE, SOLARISED, INSTANT

    struct Def {
        var label: String
        var sliders: [(String, Float)]
        var controls: [LookControl] = []
        var about: String = ""
        var variations: [String] = []
        var variationLabel: String = ""
        var defaultVariation: Int = 0
        var extra: (Float, Float) = (0, 0)
        var start: [Int: Float] = [:]
        var vig50: Float = VIG_50
    }

    var def: Def {
        switch self {
        case .OFF: return Def(label: "OFF", sliders: [])
        case .TILT_SHIFT: return Def(label: "TILT SHIFT", sliders: [("Intensity", 0.5), ("Focus", 0.5), ("Width", 0.3), ("Angle", 0.5), ("Feather", 0.5)],
            controls: [INTENSITY, c("Focus", 1), c("Width", 2), c("Angle", 3, degrees: true), c("Feather", 4), VIGNETTE, c("Depth", 7)], extra: (0, 0.5), vig50: 0.15)
        case .HOLGA: return Def(label: "PLASTIC", sliders: [("Intensity", 0.5), ("Vignette", 0.55), ("Softness", 0.3), ("Leaks", 0.80), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Softness", 2), VIGNETTE, c("Leaks", 3, choices: true), c("Saturation", 6), DEPTH],
            variations: ["OFF", "WARM", "COOL", "NEUTRAL", "MIXED", "RANDOM"], variationLabel: "LEAK", defaultVariation: 1, extra: (0.5, 0))
        case .PINHOLE: return Def(label: "PINHOLE", sliders: [("Intensity", 0.5), ("Softness", 0.3), ("Vignette", 0.5), ("", 0), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Softness", 1), VIGNETTE, DEPTH])
        case .GRAINY_FILM: return Def(label: "GRAINY FILM", sliders: [("Intensity", 0.5), ("Grain", 0.5), ("Contrast", 0.55), ("Saturation", 0.5), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Grain", 1), c("Contrast", 2), c("Saturation", 3), VIGNETTE, DEPTH], start: [3: 0])
        case .CROSS_PROCESS: return Def(label: "CROSS PROCESS", sliders: [("Intensity", 0.5), ("Colour", 0.5), ("Contrast", 0.5), ("", 0), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Colour", 1), c("Contrast", 2), VIGNETTE, DEPTH])
        case .DREAM_LENS: return Def(label: "DREAM LENS", sliders: [("Intensity", 0.5), ("Glow", 0.5), ("Softness", 0.5), ("", 0), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Glow", 1), c("Softness", 2), VIGNETTE, DEPTH])
        case .INFRARED: return Def(label: "INFRARED", sliders: [("Intensity", 0.5), ("Contrast", 0.5), ("Halation", 0.3), ("", 0), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Contrast", 1), VIGNETTE, DEPTH], about: "Infrared-inspired: a simulation from visible light, not real infrared.")
        case .CYANOTYPE: return Def(label: "CYANOTYPE", sliders: [("Intensity", 0.5), ("Contrast", 0.5), ("Paper", 0.5), ("", 0), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Contrast", 1), c("Paper", 2), VIGNETTE, DEPTH])
        case .BLEACH_BYPASS: return Def(label: "BLEACH BYPASS", sliders: [("Intensity", 0.5), ("Saturation", 0.35), ("Contrast", 0.5), ("", 0), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Saturation", 1), c("Contrast", 2), VIGNETTE, DEPTH])
        case .KINO: return Def(label: "KINO", sliders: [("Intensity", 0.5), ("Halation", 0.5), ("Coolness", 0.5), ("Grain", 0.35), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Halation", 1), c("Coolness", 2), c("Grain", 3), VIGNETTE, DEPTH])
        case .EXPIRED: return Def(label: "EXPIRED", sliders: [("Intensity", 0.5), ("Age", 0.5), ("Grain", 0.45), ("", 0), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Age", 1), c("Colour shift", -1, choices: true), c("Grain", 2), VIGNETTE, DEPTH],
            variations: ["WARM", "MAGENTA", "COOL", "RANDOM"], variationLabel: "COLOUR", defaultVariation: 1)
        case .REDSCALE: return Def(label: "REDSCALE", sliders: [("Intensity", 0.5), ("Tone", 0.45), ("Grain", 0.3), ("", 0), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Tone", 1), c("Grain", 2), VIGNETTE, DEPTH])
        case .SOLARISED: return Def(label: "SOLARISED", sliders: [("Intensity", 0.5), ("Reversal", 0.5), ("Threshold", 0.45), ("Contour", 0.35), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Reversal", 1), c("Threshold", 2), c("Contour", 3), VIGNETTE, DEPTH])
        case .INSTANT: return Def(label: "INSTANT", sliders: [("Intensity", 0.5), ("Warmth", 0.62), ("Fade", 0.5), ("Softness", 0.4), ("Depth", DEPTH_50)],
            controls: [INTENSITY, c("Warmth", 1), c("Fade", 2), c("Texture", 6), VIGNETTE, DEPTH], extra: (0.4, 0), vig50: 0.15)
        }
    }

    var label: String { def.label }
    var controls: [LookControl] { def.controls }
    var variations: [String] { def.variations }

    /// Every slider starts at 50%; [calib] says what 50% looks like.
    var defaults: [Float] {
        let d = def
        return (0..<Art.SLOTS).map { i in i == 5 ? Float(d.defaultVariation) : (d.start[i] ?? 0.5) }
    }
    /// The calibrated value each slot renders at 50%.
    var calib: [Float] {
        let d = def
        return (0..<Art.SLOTS).map { i in
            switch i {
            case 0: return 0.5
            case 5: return 0.5
            case 6: return d.extra.0
            case 7: return d.extra.1
            case 8: return d.vig50
            default: return i < d.sliders.count ? d.sliders[i].1 : 0
            }
        }
    }
    func isRandom(_ i: Int) -> Bool { i >= 0 && i < variations.count && variations[i] == "RANDOM" }
    var shown: [Int] { controls.filter { $0.slot >= 0 }.map { $0.slot } }
    /// Saved-file suffix: the look's display name.
    var fileTag: String { label.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "_", with: "-") }
    var hasDepth: Bool { def.sliders.count > 4 && def.sliders[4].0 == "Depth" }
    var depthSlot: Int { self == .TILT_SHIFT ? 7 : 4 }
    var follows: Bool { self == .TILT_SHIFT || hasDepth }
    func isFocusSlider(_ i: Int) -> Bool {
        switch self { case .TILT_SHIFT: return (1...4).contains(i) || i == 7; default: return i == 4 && hasDepth }
    }
}

/// A mode's saved shooting preferences: its values and whether it follows the guide.
final class ArtState {
    var values: [Float]
    var follow: Bool
    init(_ values: [Float], _ follow: Bool) { self.values = values; self.follow = follow }
}

/// Where a look stays sharp (frame uv; size and feather in frame heights; angle in radians).
/// type: 0 none, 1 band, 2 radial, 3 Tilt Shift band.
struct FocusMask: Equatable {
    var type: Int = 0
    var cx: Float = 0.5
    var cy: Float = 0.5
    var angle: Float = 0
    var size: Float = 0.08
    var feather: Float = 1
    var strength: Float = 0

    func encode() -> String { "\(type),\(cx),\(cy),\(angle),\(size),\(feather),\(strength)" }
}

/// A guide anchor in frame uv, with the guide line through it if that line is unambiguous.
struct FocusAnchor { let u: Float; let v: Float; let angle: Float? }

struct GuideCtx {
    let guide: Guide; let quadrant: Int; let triFlip: Bool; let anchor: Int
    let frame: CGRect; let guideFrame: CGRect
    var trueSpiral: Bool = false
}

enum Focus {
    private static let HALF_PI: Float = 1.5707964

    static func linked(_ g: GuideCtx) -> FocusAnchor? {
        let fr = g.frame, gf = g.guideFrame
        if fr.isEmpty || !GuideShape.hasAnchors(g.guide) { return nil }
        let sh = GuideShape.build(g.guide, Box(Float(gf.minX), Float(gf.minY), Float(gf.maxX), Float(gf.maxY)), g.quadrant, g.triFlip, g.trueSpiral, 1)
        if sh.anchors.isEmpty { return nil }
        let a = sh.anchors[min(max(g.anchor, 0), max(sh.anchors.count - 1, 0))]
        return FocusAnchor(u: (a.p.x - Float(fr.minX)) / Float(fr.width), v: (a.p.y - Float(fr.minY)) / Float(fr.height), angle: a.angle)
    }

    static func resolve(_ mode: ArtMode, _ raw: [Float], follow: Bool, _ g: GuideCtx?, subject: CGPoint?, tap: CGPoint? = nil, aspect: Float = 0.75) -> FocusMask {
        let link = (follow && mode.follows && g != nil) ? linked(g!) : nil
        let v = Art.eff(mode, raw)
        if mode == .TILT_SHIFT { return tiltBand(v, aspect) }
        if let t = tap, mode.hasDepth { return spot(Float(t.x), Float(t.y), v[4]) }
        if mode.hasDepth {
            if let l = link { return spot(l.u, l.v, v[4]) }
            return spot(Float(subject?.x ?? 0.5), Float(subject?.y ?? 0.5), v[4])
        }
        return FocusMask()
    }

    private static let SPOT_R: Float = 0.17
    private static let SPOT_FEATHER: Float = 0.4
    private static func spot(_ u: Float, _ v: Float, _ strength: Float) -> FocusMask {
        FocusMask(type: 2, cx: u, cy: v, angle: 0, size: SPOT_R, feather: SPOT_FEATHER, strength: strength)
    }

    static func tiltBand(_ v: [Float], _ aspect: Float) -> FocusMask {
        let a = (v[3] - 0.5) * HALF_PI
        let d = v[1] - 0.5
        let width = 0.02 + 0.22 * Float(pow(Double(v[2]), 0.75))
        return FocusMask(type: 3, cx: 0.5 - sin(a) * d / aspect, cy: 0.5 + cos(a) * d, angle: a, size: width, feather: v[4], strength: v.count > 7 ? v[7] : 0)
    }

    static func featherLen(_ m: FocusMask, _ aspect: Float) -> Float {
        if m.type != 3 { return 0.03 + m.feather * 0.55 }
        let nx = -sin(m.angle), ny = cos(m.angle)
        let cx = (m.cx - 0.5) * aspect, cy = m.cy - 0.5
        var far: Float = 0
        for sx: Float in [-0.5, 0.5] { for sy: Float in [-0.5, 0.5] {
            far = max(far, abs((sx * aspect - cx) * nx + (sy - cy) * ny))
        } }
        return max(far - m.size, 0.05) * (0.22 + 0.5 * m.feather.squareRoot())
    }

    static func tiltFocusThrough(_ u: Float, _ v: Float, _ a: Float, _ aspect: Float) -> Float {
        min(max(0.5 - sin(a) * (u - 0.5) * aspect + cos(a) * (v - 0.5), 0), 1)
    }

    /// The viewfinder's mask (frame uv, portrait) in the saved photo's own coordinates (deviceRot clockwise).
    static func toPhoto(_ m: FocusMask, _ deviceRot: Int, _ aspect: Float) -> FocusMask {
        if m.type == 0 || deviceRot == 0 { return m }
        var o = m
        if deviceRot == 180 { o.cx = 1 - m.cx; o.cy = 1 - m.cy; return o }
        let k = 1 / aspect
        let f = 0.03 + m.feather * 0.55
        let feather = m.type == 3 ? m.feather : max((f * k - 0.03) / 0.55, 0)
        if deviceRot == 90 {
            o.cx = 1 - m.cy; o.cy = m.cx; o.angle = m.angle + HALF_PI
        } else {
            o.cx = m.cy; o.cy = 1 - m.cx; o.angle = m.angle - HALF_PI
        }
        o.size = m.size * k; o.feather = feather
        return o
    }
}

/// A photo's look: enough to redo it exactly.
struct Recipe {
    let mode: ArtMode
    let values: [Float]
    let seed: Float
    var follow: Bool = false
    var mask: FocusMask = FocusMask()
    func encode() -> String { "\(mode.rawValue)|\(values.map { "\($0)" }.joined(separator: ","))|\(seed)|v2|\(follow ? 1 : 0)|\(mask.encode())" }
}

enum Art {
    static let SLOTS = 9

    static func loadState(_ prefs: UserDefaults, _ mode: ArtMode) -> ArtState {
        guard let s = prefs.string(forKey: "art3:\(mode.rawValue)") else { return ArtState(mode.defaults, false) }
        let p = s.components(separatedBy: "|")
        let raw = p[0].components(separatedBy: ",").compactMap { Float($0) }
        var v = pad(mode, raw)
        if raw.count <= 6 && mode == .CROSS_PROCESS { v[2] = mode.defaults[2] }
        return ArtState(v, p.count > 1 && p[1] == "1")
    }

    static func saveState(_ prefs: UserDefaults, _ mode: ArtMode, _ st: ArtState) {
        if mode == .OFF { return }
        prefs.set(st.values.map { "\($0)" }.joined(separator: ",") + "|" + (st.follow ? "1" : "0"), forKey: "art3:\(mode.rawValue)")
    }

    static func resetState(_ prefs: UserDefaults, _ mode: ArtMode) -> ArtState {
        prefs.removeObject(forKey: "art3:\(mode.rawValue)")
        return ArtState(mode.defaults, false)
    }

    static func pad(_ mode: ArtMode, _ v: [Float]) -> [Float] {
        let d = mode.defaults
        return (0..<SLOTS).map { i in i < v.count ? v[i] : (i == 8 ? 0 : d[i]) }
    }

    /// Slider position (0..1, 50% = calibrated) to the value the shader uses.
    static func eff(_ mode: ArtMode, _ v: [Float]) -> [Float] {
        let c = mode.calib
        return (0..<SLOTS).map { i in
            let p = i < v.count ? v[i] : 0.5
            if i == 0 || i == 5 { return p }
            return p <= 0.5 ? p / 0.5 * c[i] : c[i] + (p - 0.5) / 0.5 * (1 - c[i])
        }
    }

    /// GlLooks.radius: Tilt Shift's blur radius, 16.5% of the frame's short side at full Depth (GL's miniature tuning).
    static let MINI_RADIUS: Float = 0.165
    static func tiltRadius(_ v: [Float], _ s: Float) -> Float {
        let a = v[0]
        let ramp = a < 0.5 ? a * 2 : 1 + (a - 0.5) * 0.5
        return s * MINI_RADIUS * (v.count > 7 ? v[7] : 0) * ramp
    }

    /// Holga is a square camera: its copies come out 1:1.
    static func finishRect(_ w: Int, _ h: Int, _ mode: ArtMode) -> CGRect {
        if mode != .HOLGA || w == h { return CGRect(x: 0, y: 0, width: w, height: h) }
        let s = min(w, h)
        return CGRect(x: (w - s) / 2, y: (h - s) / 2, width: s, height: s)
    }
}
