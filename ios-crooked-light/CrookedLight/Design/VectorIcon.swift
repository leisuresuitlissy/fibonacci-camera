import UIKit

/// Draws the Android 1016 vector drawables (res/drawable/ic_*.xml, copied into the app unchanged) as images,
/// so every icon is the very same path data. Supports the path commands those files use (M L H V C S Q Z A, relative too).
enum VectorIcon {
    private struct PathDef { var d: String; var fill: UIColor?; var stroke: UIColor?; var width: CGFloat; var cap: CGLineCap; var join: CGLineJoin }
    private struct Vec { var w: CGFloat; var h: CGFloat; var vw: CGFloat; var vh: CGFloat; var paths: [PathDef] }
    private static var cache: [String: Vec] = [:]
    private static var images: [String: UIImage] = [:]

    /// The icon drawn at [size] points with its own colours, or every colour replaced by [tint].
    static func image(_ name: String, size: CGFloat? = nil, tint: UIColor? = nil) -> UIImage? {
        guard let v = load(name) else { return nil }
        let key = "\(name)|\(size ?? -1)|\(tint?.description ?? "")"
        if let i = images[key] { return i }
        let sz = CGSize(width: size ?? v.w, height: (size ?? v.w) * v.h / v.w)
        let img = UIGraphicsImageRenderer(size: sz).image { ctx in
            let c = ctx.cgContext
            c.scaleBy(x: sz.width / v.vw, y: sz.height / v.vh)
            for p in v.paths {
                let path = parse(p.d)
                if let f = p.fill, f.cgColor.alpha > 0 { c.addPath(path); c.setFillColor((tint ?? f).cgColor); c.fillPath() }
                if let s = p.stroke, p.width > 0 {
                    c.addPath(path); c.setStrokeColor((tint ?? s).cgColor); c.setLineWidth(p.width); c.setLineCap(p.cap); c.setLineJoin(p.join); c.strokePath()
                }
            }
        }
        images[key] = img
        return img
    }

    private static func load(_ name: String) -> Vec? {
        if let v = cache[name] { return v }
        guard let url = Bundle.main.url(forResource: name, withExtension: "xml"), let xml = try? String(contentsOf: url) else { return nil }
        func attr(_ tag: String, _ a: String) -> String? {
            guard let r = tag.range(of: "android:\(a)=\"") else { return nil }
            let rest = tag[r.upperBound...]
            return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
        }
        func num(_ s: String?) -> CGFloat { CGFloat(Double(s?.replacingOccurrences(of: "dp", with: "") ?? "") ?? 0) }
        func color(_ s: String?) -> UIColor? {
            guard var h = s, h.hasPrefix("#") else { return nil }
            h.removeFirst()
            guard let n = UInt64(h, radix: 16) else { return nil }
            if h.count == 8 { return UIColor(red: CGFloat((n >> 16) & 0xFF) / 255, green: CGFloat((n >> 8) & 0xFF) / 255, blue: CGFloat(n & 0xFF) / 255, alpha: CGFloat((n >> 24) & 0xFF) / 255) }
            return UIColor(rgb: UInt32(n & 0xFFFFFF))
        }
        let head = xml.components(separatedBy: "<path").first ?? xml
        var v = Vec(w: num(attr(head, "width")), h: num(attr(head, "height")), vw: num(attr(head, "viewportWidth")), vh: num(attr(head, "viewportHeight")), paths: [])
        for chunk in xml.components(separatedBy: "<path").dropFirst() {
            let tag = String(chunk.prefix(while: { $0 != ">" }))
            guard let d = attr(tag, "pathData") else { continue }
            let cap: CGLineCap = attr(tag, "strokeLineCap") == "round" ? .round : (attr(tag, "strokeLineCap") == "square" ? .square : .butt)
            let join: CGLineJoin = attr(tag, "strokeLineJoin") == "round" ? .round : (attr(tag, "strokeLineJoin") == "bevel" ? .bevel : .miter)
            v.paths.append(PathDef(d: d, fill: color(attr(tag, "fillColor")), stroke: color(attr(tag, "strokeColor")), width: num(attr(tag, "strokeWidth")), cap: cap, join: join))
        }
        cache[name] = v
        return v
    }

    /// SVG path data to a CGPath.
    static func parse(_ d: String) -> CGPath {
        let p = CGMutablePath()
        var toks: [String] = []
        var cur = ""
        let chars = Array(d)
        var i = 0
        func flush() { if !cur.isEmpty { toks.append(cur); cur = "" } }
        while i < chars.count {
            let ch = chars[i]
            if ch.isLetter && ch != "e" && ch != "E" { flush(); toks.append(String(ch)) }
            else if ch == "," || ch == " " || ch == "\n" || ch == "\t" { flush() }
            else if ch == "-" && !cur.isEmpty && !(cur.last == "e" || cur.last == "E") { flush(); cur.append(ch) }
            else if ch == "." && cur.contains(".") && !(cur.contains("e") || cur.contains("E")) { flush(); cur.append(ch) }
            else { cur.append(ch) }
            i += 1
        }
        flush()
        var k = 0
        var cmd: Character = "M"
        var pt = CGPoint.zero, start = CGPoint.zero, lastCtrl: CGPoint? = nil
        func n() -> CGFloat { defer { k += 1 }; return CGFloat(Double(toks[k]) ?? 0) }
        func hasNum() -> Bool { k < toks.count && !(toks[k].first!.isLetter) }
        while k < toks.count {
            if let f = toks[k].first, f.isLetter { cmd = f; k += 1 }
            let rel = cmd.isLowercase
            let base = rel ? pt : .zero
            switch cmd.uppercased().first! {
            case "M":
                pt = CGPoint(x: base.x + n(), y: base.y + n()); p.move(to: pt); start = pt; lastCtrl = nil
                cmd = rel ? "l" : "L"
            case "L": pt = CGPoint(x: base.x + n(), y: base.y + n()); p.addLine(to: pt); lastCtrl = nil
            case "H": pt = CGPoint(x: (rel ? pt.x : 0) + n(), y: pt.y); p.addLine(to: pt); lastCtrl = nil
            case "V": pt = CGPoint(x: pt.x, y: (rel ? pt.y : 0) + n()); p.addLine(to: pt); lastCtrl = nil
            case "C":
                let c1 = CGPoint(x: base.x + n(), y: base.y + n()), c2 = CGPoint(x: base.x + n(), y: base.y + n())
                pt = CGPoint(x: base.x + n(), y: base.y + n()); p.addCurve(to: pt, control1: c1, control2: c2); lastCtrl = c2
            case "S":
                let c1 = lastCtrl.map { CGPoint(x: 2 * pt.x - $0.x, y: 2 * pt.y - $0.y) } ?? pt
                let c2 = CGPoint(x: base.x + n(), y: base.y + n())
                pt = CGPoint(x: base.x + n(), y: base.y + n()); p.addCurve(to: pt, control1: c1, control2: c2); lastCtrl = c2
            case "Q":
                let c = CGPoint(x: base.x + n(), y: base.y + n())
                pt = CGPoint(x: base.x + n(), y: base.y + n()); p.addQuadCurve(to: pt, control: c); lastCtrl = c
            case "A":
                let rx = n(), ry = n(), rot = n(), large = n() != 0, sweep = n() != 0
                let to = CGPoint(x: base.x + n(), y: base.y + n())
                arc(p, from: pt, to: to, rx: rx, ry: ry, rot: rot, large: large, sweep: sweep)
                pt = to; lastCtrl = nil
            case "Z": p.closeSubpath(); pt = start; lastCtrl = nil
            default: k += 1
            }
            if cmd.uppercased() == "Z" { continue }
            if !hasNum() { continue }
        }
        return p
    }

    /// SVG elliptical arc to cubic Béziers (the standard endpoint-to-centre conversion).
    private static func arc(_ p: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat, rot: CGFloat, large: Bool, sweep: Bool) {
        if p0 == p1 { return }
        var rx = abs(rx0), ry = abs(ry0)
        if rx == 0 || ry == 0 { p.addLine(to: p1); return }
        let phi = rot * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lam = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lam > 1 { rx *= lam.squareRoot(); ry *= lam.squareRoot() }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var co = (max(0, num / den)).squareRoot()
        if large == sweep { co = -co }
        let cxp = co * rx * y1 / ry, cyp = -co * ry * x1 / rx
        let cx = cp * cxp - sp * cyp + (p0.x + p1.x) / 2, cy = sp * cxp + cp * cyp + (p0.y + p1.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy); return a
        }
        let t1 = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var dt = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
        let segs = Int(ceil(abs(dt) / (.pi / 2)))
        let step = dt / CGFloat(segs)
        let kk = 4.0 / 3.0 * tan(step / 4)
        var t = t1
        for _ in 0..<segs {
            let c1 = cos(t), s1 = sin(t), c2 = cos(t + step), s2 = sin(t + step)
            func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: cx + rx * x * cp - ry * y * sp, y: cy + rx * x * sp + ry * y * cp) }
            let q1 = map(c1 - kk * s1, s1 + kk * c1), q2 = map(c2 + kk * s2, s2 - kk * c2), e = map(c2, s2)
            p.addCurve(to: e, control1: q1, control2: q2)
            t += step
        }
    }
}
