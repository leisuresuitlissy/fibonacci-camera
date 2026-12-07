import UIKit

protocol OverlayListener: AnyObject {
    func onSubjectTap(_ p: CGPoint)
    func onDoubleTap()
    func onPinch(_ factor: CGFloat)
    /// A drag on the picture; return true if it moved the focus region.
    func onFocusDrag(_ dy: CGFloat) -> Bool
    func onFocusDragEnd()
}

/// Port of Android 1016 OverlayView: the guide over the viewfinder, the focus region's outline while it's adjusted,
/// and the tap-to-focus ring. Gestures: tap, double tap, vertical drag (Tilt Shift's band), pinch (zoom).
final class OverlayView: UIView, UIGestureRecognizerDelegate {
    weak var listener: OverlayListener?
    /// The camera image on screen.
    var frameRect = CGRect.zero { didSet { setNeedsDisplay() } }
    var squareGuide = false
    var guide = Guide.THIRDS
    var quadrant = 0
    var triFlip = false
    var align = 1
    var guidesHidden = false { didSet { setNeedsDisplay() } }
    var selectedAnchor = -1 { didSet { setNeedsDisplay() } }
    var guideOpacity: CGFloat { get { painter.opacity } set { painter.opacity = newValue; setNeedsDisplay() } }
    private let painter = GuidePainter(1)
    private var shownMask: FocusMask?
    private var maskAlpha: CGFloat = 0
    private var maskStart: CFTimeInterval = 0
    private var focusAt: CGPoint?
    private var focusT: CGFloat = 1
    private var focusAlpha: CGFloat = 0
    private var focusColor = UIColor.white
    private var focusStart: CFTimeInterval = 0
    private var fadeStart: CFTimeInterval = .infinity
    private var link: CADisplayLink?
    private var dragging = false

    var guideFrame: CGRect {
        if !squareGuide || frameRect.isEmpty { return frameRect }
        let s = min(frameRect.width, frameRect.height)
        return CGRect(x: frameRect.midX - s / 2, y: frameRect.midY - s / 2, width: s, height: s)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; isOpaque = false; contentMode = .redraw
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let dbl = UITapGestureRecognizer(target: self, action: #selector(doubleTapped)); dbl.numberOfTapsRequired = 2
        tap.require(toFail: dbl)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:))); pan.maximumNumberOfTouches = 1; pan.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        for g in [tap, dbl, pan, pinch] { addGestureRecognizer(g) }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped(_ g: UITapGestureRecognizer) { listener?.onSubjectTap(g.location(in: self)) }
    @objc private func doubleTapped() { listener?.onDoubleTap() }
    private var lastPanY: CGFloat = 0
    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let y = g.translation(in: self).y
        switch g.state {
        case .began: lastPanY = 0; fallthrough
        case .changed:
            let dy = y - lastPanY; lastPanY = y
            if listener?.onFocusDrag(dy) == true { dragging = true }
        case .ended, .cancelled, .failed:
            if dragging { dragging = false; listener?.onFocusDragEnd() }
        default: break
        }
    }
    private var lastScale: CGFloat = 1
    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        if g.state == .began { lastScale = 1 }
        listener?.onPinch(g.scale / lastScale); lastScale = g.scale
    }

    /// Autofocus requested at p: an Ivory ring closes in and waits for the camera's answer.
    func showFocus(_ p: CGPoint) {
        focusAt = p; focusColor = .white; focusAlpha = 1; focusT = 0; focusStart = CACurrentMediaTime(); fadeStart = .infinity
        animate()
    }

    /// true = focus confirmed (Amber), false = couldn't lock, nil = autofocus isn't available here.
    func focusResult(_ ok: Bool?) {
        guard focusAt != nil else { return }
        focusColor = ok == true ? T.amber : UIColor(rgb: 0x8A877F)
        fadeStart = CACurrentMediaTime() + (ok == true ? 0.5 : 0.25)
        animate()
    }

    /// Shows the simulated focus region while it's being adjusted; it fades away by itself.
    func showMask(_ m: FocusMask) {
        shownMask = m; maskAlpha = 1; maskStart = CACurrentMediaTime()
        animate()
    }
    func fadeMask() { if maskAlpha > 0, let m = shownMask, CACurrentMediaTime() - maskStart > 1.4 { showMask(m) } }

    private func animate() {
        if link == nil { link = CADisplayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common) }
        setNeedsDisplay()
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        var running = false
        if shownMask != nil {
            let t = now - maskStart
            maskAlpha = t < 1.4 ? 1 : max(0, 1 - CGFloat((t - 1.4) / 0.5))
            if maskAlpha > 0 { running = true }
        }
        if focusAt != nil {
            focusT = min(1, CGFloat((now - focusStart) / 0.25))
            if now > fadeStart { focusAlpha = max(0, 1 - CGFloat((now - fadeStart) / 0.5)) }
            if focusAlpha > 0 { running = true }
        }
        setNeedsDisplay()
        if !running { link?.invalidate(); link = nil }
    }

    override func draw(_ rect: CGRect) {
        guard !frameRect.isEmpty, let c = UIGraphicsGetCurrentContext() else { return }
        c.setStrokeColor(UIColor.white.withAlphaComponent(26 / 255).cgColor); c.setLineWidth(1 / (window?.screen.scale ?? 3))
        c.stroke(frameRect)
        if !guidesHidden { painter.draw(c, guideFrame, guide, quadrant, triFlip, trueSpiral: false, align: align, selected: selectedAnchor) }
        drawMask(c)
        if let p = focusAt, focusAlpha > 0 {
            let r = 34 - 8 * focusT
            c.setStrokeColor(focusColor.withAlphaComponent(230 / 255 * focusAlpha).cgColor); c.setLineWidth(1.5)
            c.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        }
    }

    private func drawMask(_ c: CGContext) {
        guard let m = shownMask, maskAlpha > 0.01 else { return }
        let fr = frameRect, h = fr.height
        let cx = fr.minX + CGFloat(m.cx) * fr.width, cy = fr.minY + CGFloat(m.cy) * h
        let inner = CGFloat(m.size) * h, outer = CGFloat(m.size + Focus.featherLen(m, Float(fr.width / h))) * h
        c.saveGState(); c.clip(to: fr)
        let line = T.amber.withAlphaComponent(220 / 255 * maskAlpha).cgColor, soft = T.amber.withAlphaComponent(140 / 255 * maskAlpha).cgColor
        func stroke(_ p: () -> Void, solid: Bool) {
            c.setStrokeColor(solid ? line : soft); c.setLineWidth(solid ? 1.3 : 1)
            c.setLineDash(phase: 0, lengths: solid ? [] : [4, 5]); p(); c.strokePath()
        }
        if m.type == 2 {
            stroke({ c.addEllipse(in: CGRect(x: cx - inner, y: cy - inner, width: 2 * inner, height: 2 * inner)) }, solid: true)
            stroke({ c.addEllipse(in: CGRect(x: cx - outer, y: cy - outer, width: 2 * outer, height: 2 * outer)) }, solid: false)
            stroke({ c.addEllipse(in: CGRect(x: cx - 3, y: cy - 3, width: 6, height: 6)) }, solid: true)
        } else if m.type == 1 || m.type == 3 {
            let ux = CGFloat(cos(m.angle)), uy = CGFloat(sin(m.angle))
            let nx = -uy, ny = ux
            let len = fr.width + fr.height
            for (off, solid) in [(inner, true), (-inner, true), (outer, false), (-outer, false)] {
                let ox = cx + nx * off, oy = cy + ny * off
                stroke({ c.move(to: CGPoint(x: ox - ux * len, y: oy - uy * len)); c.addLine(to: CGPoint(x: ox + ux * len, y: oy + uy * len)) }, solid: solid)
            }
        }
        c.restoreGState()
    }
}
