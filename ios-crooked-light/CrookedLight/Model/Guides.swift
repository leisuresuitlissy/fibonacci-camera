import Foundation
import UIKit

// Port of Android 1016 Geometry.kt (Guide, Spiral), GuideShape.kt and GuidePainter.kt.

let PHI = 1.6180339887498949

enum Guide: String, CaseIterable {
    case OFF, THIRDS, PHI_GRID, SPIRAL, TRIANGLES, DIAGONALS, DYNAMIC, CENTRE, MARKS
}

/// A golden spiral with its eye at the origin, longest box side normalised to 1. Orientation 0..3 = eye
/// top-left, top-right, bottom-left, bottom-right; the long side is vertical unless [wide].
final class Spiral {
    let pts: [Float]; let bw: Float; let bh: Float; let ox: Float; let oy: Float
    var eyeFx: Float { -ox / bw }
    var eyeFy: Float { -oy / bh }
    init(_ pts: [Float], _ bw: Float, _ bh: Float, _ ox: Float, _ oy: Float) { self.pts = pts; self.bw = bw; self.bh = bh; self.ox = ox; self.oy = oy }

    private static var cache: [Int: Spiral] = [:]
    static func of(_ quadrant: Int, wide: Bool = false, turns: Double = 2.25) -> Spiral {
        let key = quadrant + (wide ? 4 : 0)
        if let s = cache[key] { return s }
        let s = build(quadrant, wide, turns); cache[key] = s; return s
    }

    private static func build(_ quadrant: Int, _ wide: Bool, _ turns: Double) -> Spiral {
        let b = log(PHI) / (Double.pi / 2)
        let n = 600
        var xs = [Double](repeating: 0, count: n + 1), ys = [Double](repeating: 0, count: n + 1)
        let flipX = quadrant == 1 || quadrant == 3
        let flipY = quadrant == 2 || quadrant == 3
        for i in 0...n {
            let th = turns * 2 * Double.pi * Double(i) / Double(n)
            let r = exp(b * th)
            var x = r * cos(th), y = r * sin(th)
            if wide { let t = x; x = y; y = t }
            if flipX { x = -x }
            if flipY { y = -y }
            xs[i] = x; ys[i] = y
        }
        let ex = xs[0], ey = ys[0]
        let mnx = xs.min()!, mxx = xs.max()!, mny = ys.min()!, mxy = ys.max()!
        let bw = mxx - mnx, bh = mxy - mny
        let k = 1.0 / max(bw, bh)
        var pts = [Float](repeating: 0, count: (n + 1) * 2)
        for i in 0...n { pts[i * 2] = Float((xs[i] - ex) * k); pts[i * 2 + 1] = Float((ys[i] - ey) * k) }
        let s = Spiral(pts, Float(bw * k), Float(bh * k), Float((mnx - ex) * k), Float((mny - ey) * k))
        let wantLeft = !flipX, wantTop = !flipY
        let fixX = (s.eyeFx < 0.5) != wantLeft
        let fixY = (s.eyeFy < 0.5) != wantTop
        if !fixX && !fixY { return s }
        for i in 0...n { if fixX { pts[i * 2] = -pts[i * 2] }; if fixY { pts[i * 2 + 1] = -pts[i * 2 + 1] } }
        let nox = fixX ? -(s.ox + s.bw) : s.ox
        let noy = fixY ? -(s.oy + s.bh) : s.oy
        return Spiral(pts, s.bw, s.bh, nox, noy)
    }
}

struct Pt { var x: Float; var y: Float
    init(_ x: Float, _ y: Float) { self.x = x; self.y = y }
    func dist(_ o: Pt) -> Float { hypot(x - o.x, y - o.y) }
}

struct Box {
    let l: Float, t: Float, r: Float, b: Float
    init(_ l: Float, _ t: Float, _ r: Float, _ b: Float) { self.l = l; self.t = t; self.r = r; self.b = b }
    var w: Float { r - l }; var h: Float { b - t }
    var cx: Float { (l + r) / 2 }; var cy: Float { (t + b) / 2 }
    var tl: Pt { Pt(l, t) }; var tr: Pt { Pt(r, t) }; var bl: Pt { Pt(l, b) }; var br: Pt { Pt(r, b) }
}

struct Seg { let a: Pt; let b: Pt; var dashed: Bool = false }

struct Marker {
    static let RING = 0, BIG_RING = 1, DOT = 2
    let p: Pt; let radiusDp: Float; let kind: Int
}

struct Anchor { let p: Pt; var angle: Float? = nil }

struct Shape { let segs: [Seg]; let curve: [Pt]; let markers: [Marker]; let anchors: [Anchor] }

enum GuideShape {
    private static let EMPTY = Shape(segs: [], curve: [], markers: [], anchors: [])

    static func hasAnchors(_ g: Guide) -> Bool { g != .OFF && g != .MARKS }

    static func foot(_ a: Pt, _ b: Pt, _ p: Pt) -> Pt {
        let vx = b.x - a.x, vy = b.y - a.y
        let t = ((p.x - a.x) * vx + (p.y - a.y) * vy) / (vx * vx + vy * vy)
        return Pt(a.x + vx * t, a.y + vy * t)
    }

    static func exit(_ p: Pt, _ dx: Float, _ dy: Float, _ f: Box) -> Pt {
        var t = Float.greatestFiniteMagnitude
        if dx > 0 { t = min(t, (f.r - p.x) / dx) } else if dx < 0 { t = min(t, (f.l - p.x) / dx) }
        if dy > 0 { t = min(t, (f.b - p.y) / dy) } else if dy < 0 { t = min(t, (f.t - p.y) / dy) }
        return Pt(p.x + dx * t, p.y + dy * t)
    }

    static func cross(_ s1: Seg, _ s2: Seg) -> Pt? {
        let d1x = s1.b.x - s1.a.x, d1y = s1.b.y - s1.a.y
        let d2x = s2.b.x - s2.a.x, d2y = s2.b.y - s2.a.y
        let den = d1x * d2y - d1y * d2x
        if abs(den) < 1e-6 { return nil }
        let ex = s2.a.x - s1.a.x, ey = s2.a.y - s1.a.y
        let t = (ex * d2y - ey * d2x) / den
        let u = (ex * d1y - ey * d1x) / den
        let e: Float = 1e-4
        if t < -e || t > 1 + e || u < -e || u > 1 + e { return nil }
        return Pt(s1.a.x + d1x * t, s1.a.y + d1y * t)
    }

    private static func ang(_ a: Pt, _ b: Pt) -> Float { atan2(b.y - a.y, b.x - a.x) }

    static func build(_ guide: Guide, _ f: Box, _ quadrant: Int, _ triFlip: Bool, _ trueSpiral: Bool = false, _ align: Int = 1) -> Shape {
        if f.w <= 0 || f.h <= 0 { return EMPTY }
        switch guide {
        case .OFF: return EMPTY
        case .THIRDS: return grid(f, 1 / 3)
        case .PHI_GRID: return grid(f, Float(1 - 1 / PHI))
        case .SPIRAL: return spiral(f, quadrant, trueSpiral, align)
        case .TRIANGLES: return triangles(f, triFlip)
        case .DIAGONALS: return diagonals(f)
        case .DYNAMIC: return dynamic(f)
        case .CENTRE: return centre(f)
        case .MARKS: return marks(f)
        }
    }

    private static func grid(_ f: Box, _ a: Float) -> Shape {
        var segs: [Seg] = []
        for k in [a, 1 - a] {
            let x = f.l + k * f.w, y = f.t + k * f.h
            segs.append(Seg(a: Pt(x, f.t), b: Pt(x, f.b))); segs.append(Seg(a: Pt(f.l, y), b: Pt(f.r, y)))
        }
        let pts = [Pt(f.l + a * f.w, f.t + a * f.h), Pt(f.r - a * f.w, f.t + a * f.h), Pt(f.l + a * f.w, f.b - a * f.h), Pt(f.r - a * f.w, f.b - a * f.h)]
        return Shape(segs: segs, curve: [], markers: pts.map { Marker(p: $0, radiusDp: 2, kind: Marker.RING) }, anchors: pts.map { Anchor(p: $0) })
    }

    private static func spiral(_ f: Box, _ quadrant: Int, _ trueSpiral: Bool, _ align: Int) -> Shape {
        let s = Spiral.of(quadrant, wide: trueSpiral && f.w > f.h)
        let eye: Pt; let u: Float
        if trueSpiral {
            u = min(f.w / s.bw, f.h / s.bh)
            let left = f.l + (f.w - s.bw * u) / 2, top = f.t + (f.h - s.bh * u) / 2
            eye = Pt(left - s.ox * u, top - s.oy * u)
        } else {
            u = f.h / s.bh
            let boxW = s.bw * u
            let left: Float = align == 0 ? f.l : (align == 2 ? f.r - boxW : f.l + (f.w - boxW) / 2)
            eye = Pt(left - s.ox * u, f.t - s.oy * u)
        }
        var curve: [Pt] = []; curve.reserveCapacity(s.pts.count / 2)
        var i = 0
        while i < s.pts.count { curve.append(Pt(eye.x + s.pts[i] * u, eye.y + s.pts[i + 1] * u)); i += 2 }
        return Shape(segs: [], curve: curve, markers: [Marker(p: eye, radiusDp: 2.4, kind: Marker.RING)], anchors: [Anchor(p: eye)])
    }

    private static func triangles(_ f: Box, _ flip: Bool) -> Shape {
        let a: Pt, b: Pt, c1: Pt, c2: Pt
        if !flip { a = f.tl; b = f.br; c1 = f.tr; c2 = f.bl } else { a = f.tr; b = f.bl; c1 = f.tl; c2 = f.br }
        let f1 = foot(a, b, c1), f2 = foot(a, b, c2)
        let dir = ang(a, b)
        return Shape(segs: [Seg(a: a, b: b), Seg(a: c1, b: f1), Seg(a: c2, b: f2)], curve: [],
                     markers: [Marker(p: f1, radiusDp: 2.4, kind: Marker.RING), Marker(p: f2, radiusDp: 2.4, kind: Marker.RING)],
                     anchors: [Anchor(p: f1, angle: dir), Anchor(p: f2, angle: dir)])
    }

    private static func diagonals(_ f: Box) -> Shape {
        var segs: [Seg] = [], marks: [Marker] = []
        for (p, d) in [(f.tl, (Float(1), Float(1))), (f.tr, (-1, 1)), (f.bl, (1, -1)), (f.br, (-1, -1))] {
            let q = exit(p, d.0, d.1, f); segs.append(Seg(a: p, b: q)); marks.append(Marker(p: q, radiusDp: 2.4, kind: Marker.RING))
        }
        var crossings: [Pt] = []
        for i in 0..<segs.count { for j in (i + 1)..<segs.count {
            guard let c = cross(segs[i], segs[j]) else { continue }
            let onEdge = abs(c.x - f.l) < 0.5 || abs(c.x - f.r) < 0.5 || abs(c.y - f.t) < 0.5 || abs(c.y - f.b) < 0.5
            if !onEdge && !crossings.contains(where: { $0.dist(c) < 0.5 }) { crossings.append(c) }
        } }
        crossings.sort { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }
        return Shape(segs: segs, curve: [], markers: marks, anchors: crossings.map { Anchor(p: $0) })
    }

    private static func dynamic(_ f: Box) -> Shape {
        var segs = [Seg(a: f.tl, b: f.br), Seg(a: f.tr, b: f.bl)]
        var marks: [Marker] = [], anchors: [Anchor] = []
        func recip(_ p: Pt, _ a: Pt, _ b: Pt) {
            let ft = foot(a, b, p)
            let dx = ft.x - p.x, dy = ft.y - p.y, n = hypot(dx, dy)
            segs.append(Seg(a: p, b: exit(p, dx / n, dy / n, f)))
            marks.append(Marker(p: ft, radiusDp: 2.4, kind: Marker.RING)); anchors.append(Anchor(p: ft, angle: ang(a, b)))
        }
        recip(f.tl, f.tr, f.bl); recip(f.br, f.tr, f.bl); recip(f.tr, f.tl, f.br); recip(f.bl, f.tl, f.br)
        return Shape(segs: segs, curve: [], markers: marks, anchors: anchors)
    }

    private static func centre(_ f: Box) -> Shape {
        let c = Pt(f.cx, f.cy)
        return Shape(segs: [Seg(a: Pt(f.cx, f.t), b: Pt(f.cx, f.b)), Seg(a: Pt(f.l, f.cy), b: Pt(f.r, f.cy))], curve: [],
                     markers: [Marker(p: c, radiusDp: 13.5, kind: Marker.BIG_RING), Marker(p: c, radiusDp: 1.8, kind: Marker.DOT)], anchors: [Anchor(p: c)])
    }

    private static func marks(_ f: Box) -> Shape {
        var segs: [Seg] = []
        let h45 = f.w * 1.25
        if h45 <= f.h + 0.5 {
            let t = f.t + (f.h - h45) / 2, b = t + h45
            segs.append(Seg(a: Pt(f.l, t), b: Pt(f.r, t), dashed: true)); segs.append(Seg(a: Pt(f.r, t), b: Pt(f.r, b), dashed: true))
            segs.append(Seg(a: Pt(f.r, b), b: Pt(f.l, b), dashed: true)); segs.append(Seg(a: Pt(f.l, b), b: Pt(f.l, t), dashed: true))
        }
        let h11 = f.w
        if h11 <= f.h {
            let t = f.t + (f.h - h11) / 2
            segs.append(Seg(a: Pt(f.l, t), b: Pt(f.r, t), dashed: true)); segs.append(Seg(a: Pt(f.l, t + h11), b: Pt(f.r, t + h11), dashed: true))
        }
        return Shape(segs: segs, curve: [], markers: [], anchors: [])
    }

    static func nearest(_ shape: Shape, _ p: Pt) -> Int {
        shape.anchors.indices.min(by: { shape.anchors[$0].p.dist(p) < shape.anchors[$1].p.dist(p) }) ?? -1
    }
}

/// GuidePainter: Ivory lines at one weight (1pt), small Amber marker rings. [d] is points per dp (1 on iOS).
final class GuidePainter {
    static let GUIDE_STROKE_DP: CGFloat = 1
    private static let MARKER_STROKE_DP: CGFloat = 1.15
    var opacity: CGFloat = 0.75
    private let d: CGFloat
    init(_ d: CGFloat = 1) { self.d = d }

    func draw(_ c: CGContext, _ fr: CGRect, _ guide: Guide, _ quadrant: Int, _ triFlip: Bool, trueSpiral: Bool, align: Int = 1, selected: Int = -1) {
        let sh = GuideShape.build(guide, Box(Float(fr.minX), Float(fr.minY), Float(fr.maxX), Float(fr.maxY)), quadrant, triFlip, trueSpiral, align)
        let ivory = T.ivory.withAlphaComponent(opacity).cgColor
        let marker = T.marker.withAlphaComponent(opacity).cgColor
        c.saveGState()
        c.setLineCap(.round); c.setLineJoin(.round)
        c.setLineWidth(GuidePainter.GUIDE_STROKE_DP * d); c.setStrokeColor(ivory)
        for sg in sh.segs {
            c.setLineDash(phase: 0, lengths: sg.dashed ? [5 * d, 5 * d] : [])
            c.move(to: CGPoint(x: CGFloat(sg.a.x), y: CGFloat(sg.a.y))); c.addLine(to: CGPoint(x: CGFloat(sg.b.x), y: CGFloat(sg.b.y))); c.strokePath()
        }
        c.setLineDash(phase: 0, lengths: [])
        if !sh.curve.isEmpty {
            c.move(to: CGPoint(x: CGFloat(sh.curve[0].x), y: CGFloat(sh.curve[0].y)))
            for p in sh.curve.dropFirst() { c.addLine(to: CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))) }
            c.strokePath()
        }
        func circle(_ p: Pt, _ r: CGFloat) -> CGRect { CGRect(x: CGFloat(p.x) - r, y: CGFloat(p.y) - r, width: 2 * r, height: 2 * r) }
        c.setLineWidth(GuidePainter.MARKER_STROKE_DP * d)
        for m in sh.markers {
            let r = CGFloat(m.radiusDp) * d
            switch m.kind {
            case Marker.BIG_RING: c.setStrokeColor(ivory); c.strokeEllipse(in: circle(m.p, r))
            case Marker.DOT: c.setFillColor(marker); c.fillEllipse(in: circle(m.p, r))
            default: c.setStrokeColor(marker); c.strokeEllipse(in: circle(m.p, r))
            }
        }
        if selected >= 0 && selected < sh.anchors.count {
            let a = sh.anchors[selected].p
            c.setFillColor(marker); c.fillEllipse(in: circle(a, 2.4 * d))
            c.setStrokeColor(marker); c.strokeEllipse(in: circle(a, 7 * d))
        }
        c.restoreGState()
    }
}
