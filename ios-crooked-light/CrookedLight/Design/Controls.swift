import UIKit

// Ports of Android 1016 Ui.kt widgets: FadeScroller, TileView, ValueSlider, EvSlider, SwitchView, plus Haptics/Detents.

enum Haptics {
    static var enabled = true
    private static let light = UISelectionFeedbackGenerator()
    private static let medium = UIImpactFeedbackGenerator(style: .light)
    private static let note = UINotificationFeedbackGenerator()
    /// A slider detent: the lightest tick the phone has.
    static func tick() { if enabled { light.selectionChanged() } }
    /// A slightly firmer tick, for a slider's neutral point.
    static func neutral() { if enabled { medium.impactOccurred() } }
    /// Something landed.
    static func confirm() { if enabled { note.notificationOccurred(.success) } }
}

/// Detents for a continuous slider: a tick each time the thumb crosses a tenth of its travel (and at both ends).
final class Detents {
    private let neutral: Float?
    private let h: Float = 0.15
    private var cell = 0
    private var end = -1
    init(_ neutral: Float? = nil) { self.neutral = neutral }
    func begin(_ f: Float) { let x = f * 10; cell = min(max(Int(floor(x)), 0), 10); end = endOf(x) }
    func move(_ f: Float) {
        let x = min(max(f * 10, 0), 10)
        let e = endOf(x)
        if e >= 0 && e != end { end = e; cell = e; Haptics.tick(); return }
        if e < 0 { end = -1 }
        if x >= Float(cell) + 1 + h || x < Float(cell) - h {
            let old = cell
            cell = min(max(Int(floor(x)), 0), 10)
            if let n0 = neutral {
                let n = n0 * 10
                let lo = Float(min(old, cell) + 1), hi = Float(max(old, cell))
                if Float(min(old, cell)) < n && n <= Float(max(old, cell)) + 0.0001 && n >= lo - 0.0001 && n <= hi + 0.0001 { Haptics.neutral(); return }
            }
            Haptics.tick()
        }
    }
    private func endOf(_ x: Float) -> Int { x <= 0.001 ? 0 : (x >= 9.999 ? 10 : -1) }
}

/// A horizontal scroller with Carbon fades on each edge while there is more content beyond it.
final class FadeScroller: UIScrollView {
    let content = UIView()
    private let fadeW: CGFloat
    private let left = CAGradientLayer(), right = CAGradientLayer()
    init(fadeW: CGFloat, color: UIColor = T.carbon) {
        self.fadeW = fadeW
        super.init(frame: .zero)
        showsHorizontalScrollIndicator = false; showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = false; bounces = false; clipsToBounds = true
        addSubview(content)
        for (g, flip) in [(left, false), (right, true)] {
            g.colors = flip ? [color.withAlphaComponent(0).cgColor, color.cgColor] : [color.cgColor, color.withAlphaComponent(0).cgColor]
            g.startPoint = CGPoint(x: 0, y: 0.5); g.endPoint = CGPoint(x: 1, y: 0.5)
            layer.addSublayer(g)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func setContentWidth(_ w: CGFloat) { content.frame = CGRect(x: 0, y: 0, width: w, height: bounds.height); contentSize = CGSize(width: w, height: bounds.height) }

    override func layoutSubviews() {
        super.layoutSubviews()
        content.frame.size.height = bounds.height
        CATransaction.begin(); CATransaction.setDisableActions(true)
        left.frame = CGRect(x: contentOffset.x, y: 0, width: fadeW, height: bounds.height)
        right.frame = CGRect(x: contentOffset.x + bounds.width - fadeW, y: 0, width: fadeW, height: bounds.height)
        left.isHidden = contentOffset.x <= 0.5
        right.isHidden = contentOffset.x + bounds.width >= contentSize.width - 0.5
        CATransaction.commit()
    }

    /// Brings [v] fully into view (clear of the fades) without jumping if it already is.
    func reveal(_ v: UIView, animated: Bool = true) {
        guard bounds.width > 0 else { DispatchQueue.main.async { self.reveal(v, animated: false) }; return }
        let f = v.convert(v.bounds, to: content)
        var x: CGFloat
        if f.minX - fadeW < contentOffset.x { x = f.minX - fadeW }
        else if f.maxX + fadeW > contentOffset.x + bounds.width { x = f.maxX + fadeW - bounds.width }
        else { return }
        x = max(0, min(x, max(0, contentSize.width - bounds.width)))
        setContentOffset(CGPoint(x: x, y: 0), animated: animated)
    }
}

/// A thumbnail with a label underneath (Look and Compose pickers, guide variants).
final class TileView: UIControl {
    var chosen = false { didSet { setNeedsDisplay() } }
    private let art: UIImage?
    private let boxW: CGFloat, boxH: CGFloat, artRect: CGRect, radius: CGFloat, fill: UIColor?, label: String, labelSize: CGFloat, crop: Bool
    private var offset: CGFloat = 0
    private var reading = false
    private var link: CADisplayLink?
    private var hold: Timer?

    init(art: UIImage?, boxW: CGFloat, boxH: CGFloat, artRect: CGRect, radius: CGFloat, fill: UIColor?, label: String, labelSize: CGFloat, crop: Bool) {
        self.art = art; self.boxW = boxW; self.boxH = boxH; self.artRect = artRect; self.radius = radius; self.fill = fill
        self.label = label; self.labelSize = labelSize; self.crop = crop
        super.init(frame: CGRect(x: 0, y: 0, width: boxW, height: boxH + 2 + labelSize * 1.2))
        backgroundColor = .clear; isOpaque = false
        accessibilityLabel = label
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: CGSize { CGSize(width: boxW, height: (boxH + 2 + labelSize * 1.2).rounded()) }

    private var font: UIFont { chosen ? T.semibold(labelSize) : T.medium(labelSize) }

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let box = CGRect(x: 0, y: 0, width: boxW, height: boxH)
        c.saveGState()
        UIBezierPath(roundedRect: box, cornerRadius: radius).addClip()
        if let f = fill { f.setFill(); c.fill(box) }
        if let a = art, let cg = a.cgImage {
            var src = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
            if crop {
                let sa = CGFloat(cg.width) / CGFloat(cg.height), da = artRect.width / artRect.height
                if sa > da { let w = (CGFloat(cg.height) * da).rounded(); src = CGRect(x: (CGFloat(cg.width) - w) / 2, y: 0, width: w, height: CGFloat(cg.height)) }
                else { let h = (CGFloat(cg.width) / da).rounded(); src = CGRect(x: 0, y: (CGFloat(cg.height) - h) / 2, width: CGFloat(cg.width), height: h) }
            }
            if let part = cg.cropping(to: src) { c.interpolationQuality = .high; UIImage(cgImage: part).draw(in: artRect) }
        }
        c.restoreGState()
        let sw: CGFloat = chosen ? 2 : 1
        let p = UIBezierPath(roundedRect: box.insetBy(dx: sw / 2, dy: sw / 2), cornerRadius: max(radius - sw / 2, 0))
        p.lineWidth = sw; (chosen ? T.amber : T.border).setStroke(); p.stroke()
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: chosen ? T.amber : T.ivory]
        let full = (label as NSString).size(withAttributes: attrs).width
        let lineH = labelSize * 1.2
        let y = boxH + 2 + (lineH - font.lineHeight) / 2
        c.saveGState(); c.clip(to: CGRect(x: 0, y: boxH, width: boxW, height: bounds.height - boxH))
        if full <= boxW { (label as NSString).draw(at: CGPoint(x: (boxW - full) / 2, y: y), withAttributes: attrs) }
        else if reading || offset > 0 { (label as NSString).draw(at: CGPoint(x: -offset, y: y), withAttributes: attrs) }
        else {
            var t = label
            while t.count > 1 && ((t + "…") as NSString).size(withAttributes: attrs).width > boxW { t.removeLast() }
            t += "…"
            let tw = (t as NSString).size(withAttributes: attrs).width
            (t as NSString).draw(at: CGPoint(x: (boxW - tw) / 2, y: y), withAttributes: attrs)
        }
        c.restoreGState()
    }

    // holding a long name scrolls it through the tile's width (about 30pt a second), letting go brings it back
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        hold?.invalidate()
        hold = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in self?.startReading() }
        return super.beginTracking(touch, with: event)
    }
    override func endTracking(_ touch: UITouch?, with event: UIEvent?) { super.endTracking(touch, with: event); stopReading() }
    override func cancelTracking(with event: UIEvent?) { super.cancelTracking(with: event); stopReading() }
    private var readStart: CFTimeInterval = 0
    private func startReading() {
        let over = (label as NSString).size(withAttributes: [.font: font]).width - boxW
        guard over > 0 else { return }
        reading = true; readStart = CACurrentMediaTime() + 0.25
        link = CADisplayLink(target: self, selector: #selector(step)); link?.add(to: .main, forMode: .common)
    }
    @objc private func step() {
        let over = (label as NSString).size(withAttributes: [.font: font]).width - boxW
        if reading { offset = min(over, max(0, CGFloat(CACurrentMediaTime() - readStart) * 30)) }
        else { offset = max(0, offset - over / 0.22 / 60); if offset <= 0 { link?.invalidate(); link = nil } }
        setNeedsDisplay()
    }
    private func stopReading() { hold?.invalidate(); if reading { reading = false } else if link == nil { offset = 0 } }
}

/// The Look slider: 4pt rail, Amber fill, faint ticks every 10%, an 18pt handle.
final class ValueSlider: UIView {
    var value: Float = 0.5 { didSet { value = min(max(value, 0), 1); setNeedsDisplay() } }
    var enabledLook = true { didSet { alpha = enabledLook && !locked ? 1 : 0.4; setNeedsDisplay() } }
    var locked = false { didSet { alpha = enabledLook && !locked ? 1 : 0.4 } }
    var onChange: ((Float) -> Void)?
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    private let ticks: Bool
    private let handleColor: UIColor
    private let det: Detents
    init(ticks: Bool = true, neutral: Float? = nil, handleColor: UIColor = T.handle) {
        self.ticks = ticks; self.handleColor = handleColor; det = Detents(neutral)
        super.init(frame: .zero)
        backgroundColor = .clear; isOpaque = false
        isAccessibilityElement = true; accessibilityTraits = .adjustable
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        let w = bounds.width, cy = bounds.height / 2
        T.border.setFill(); UIBezierPath(roundedRect: CGRect(x: 0, y: cy - 2, width: w, height: 4), cornerRadius: 2).fill()
        let v = CGFloat(enabledLook ? value : 0)
        if enabledLook && v > 0 { T.amber.setFill(); UIBezierPath(roundedRect: CGRect(x: 0, y: cy - 2, width: v * w, height: 4), cornerRadius: 2).fill() }
        if ticks { UIColor.white.withAlphaComponent(0.12).setFill(); for i in 1...9 { UIRectFill(CGRect(x: w * CGFloat(i) / 10, y: cy - 2, width: 1, height: 4)) } }
        let hx = min(max(v * w, 9), w - 9)
        handleColor.setFill(); UIBezierPath(ovalIn: CGRect(x: hx - 9, y: cy - 9, width: 18, height: 18)).fill()
    }

    private func f(_ t: UITouch) -> Float { Float(min(max(t.location(in: self).x / max(bounds.width, 1), 0), 1)) }
    private var active: Bool { isUserInteractionEnabled && enabledLook && !locked }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { guard active, let t = touches.first else { return }; det.begin(value); onStart?(); set(f(t)) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { guard active, let t = touches.first else { return }; set(f(t)) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { guard active, let t = touches.first else { return }; set(f(t)); onStop?() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { guard active else { return }; onStop?() }
    private func set(_ x: Float) { if abs(x - value) < 0.0005 { return }; det.move(x); value = x; onChange?(x) }
    override func accessibilityIncrement() { set(min(1, value + 0.05)) }
    override func accessibilityDecrement() { set(max(0, value - 0.05)) }
}

/// Exposure compensation from −2 to +2 EV: neutral zero in Amber, whole stops marked, quarter stops faint.
final class EvSlider: UIView {
    var ev: Float = 0 { didSet { ev = min(max(ev, -2), 2); setNeedsDisplay() } }
    var onChange: ((Float) -> Void)?
    var onDoubleTap: (() -> Void)?
    private let det = Detents(0.5)
    private var lastUp: TimeInterval = 0
    private var swallow = false
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isOpaque = false }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        let w = bounds.width - 1, ty: CGFloat = 12
        T.border.setFill(); UIBezierPath(roundedRect: CGRect(x: 0, y: ty, width: w + 1, height: 4), cornerRadius: 2).fill()
        for i in 0...16 {
            let x = w * CGFloat(i) / 16
            if i == 8 { T.amber.setFill(); UIRectFill(CGRect(x: x, y: ty - 4, width: 1, height: 12)) }
            else if i % 4 == 0 { T.ivory.withAlphaComponent(0.38).setFill(); UIRectFill(CGRect(x: x, y: ty - 4, width: 1, height: 12)) }
            else { T.ivory.withAlphaComponent(0.12).setFill(); UIRectFill(CGRect(x: x, y: ty, width: 1, height: 4)) }
        }
        let hx = min(max(w * CGFloat(ev + 2) / 4 + 0.5, 9), w + 1 - 9)
        T.ivory.setFill(); UIBezierPath(ovalIn: CGRect(x: hx - 9, y: ty + 2 - 9, width: 18, height: 18)).fill()
    }
    private func f(_ t: UITouch) -> Float { Float(min(max(t.location(in: self).x / max(bounds.width, 1), 0), 1)) }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        if onDoubleTap != nil && t.timestamp - lastUp < 0.3 { swallow = true; onDoubleTap?(); return }
        swallow = false; det.begin((ev + 2) / 4); move(f(t))
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { if !swallow, let t = touches.first { move(f(t)) } }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { if let t = touches.first { if !swallow { move(f(t)) }; lastUp = t.timestamp }; swallow = false }
    private func move(_ x: Float) { det.move(x); onChange?(x * 4 - 2) }
}

/// The Settings switch: a 36×22 track, 18pt knob, in a 44pt touch target.
final class SwitchView: UIControl {
    var checked = false { didSet { setNeedsDisplay(); accessibilityValue = checked ? "on" : "off" } }
    var onToggle: ((Bool) -> Void)?
    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        backgroundColor = .clear; isOpaque = false
        addTarget(self, action: #selector(tap), for: .touchUpInside)
        isAccessibilityElement = true; accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: CGSize { CGSize(width: 44, height: 44) }
    @objc private func tap() { checked.toggle(); onToggle?(checked) }
    override var isEnabled: Bool { didSet { setNeedsDisplay() } }
    override func draw(_ rect: CGRect) {
        let l: CGFloat = 4, t: CGFloat = 11
        (checked ? T.amber : T.border).setFill()
        UIBezierPath(roundedRect: CGRect(x: l, y: t, width: 36, height: 22), cornerRadius: 11).fill()
        (checked ? T.carbon : T.ivory).setFill()
        let cx = checked ? l + 25 : l + 11
        UIBezierPath(ovalIn: CGRect(x: cx - 9, y: t + 2, width: 18, height: 18)).fill()
    }
}

/// An outlined pill with an icon and a caps label (Reset all), 26pt tall inside a 44pt touch target.
final class PillButton: UIControl {
    let icon = UIImageView()
    let label: UILabel
    private let pill = UIView()
    init(icon name: String, iconSize: CGFloat = 12, title: String) {
        label = makeLabel(title, T.medium(11), T.ivory, caps: true)
        super.init(frame: .zero)
        pill.backgroundColor = T.carbon; pill.layer.cornerRadius = 13; pill.layer.borderWidth = 1; pill.layer.borderColor = T.ivory.cgColor
        pill.isUserInteractionEnabled = false
        addSubview(pill)
        icon.image = VectorIcon.image(name, size: iconSize); icon.isUserInteractionEnabled = false
        addSubview(icon); addSubview(label)
        accessibilityLabel = title
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        pill.frame = CGRect(x: 0, y: 9, width: bounds.width, height: bounds.height - 18)
        label.sizeToFit()
        let total = 12 + 5 + label.bounds.width
        let x0 = (bounds.width - total) / 2
        icon.frame = CGRect(x: x0, y: (bounds.height - 12) / 2, width: 12, height: 12)
        label.frame.origin = CGPoint(x: x0 + 17, y: (bounds.height - label.bounds.height) / 2)
    }
}
