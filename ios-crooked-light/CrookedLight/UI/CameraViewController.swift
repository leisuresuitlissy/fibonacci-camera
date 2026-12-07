import UIKit
import AVFoundation
import Photos
import ImageIO
import UniformTypeIdentifiers

/// Port of Android 1016 MainActivity's camera screen. Layout, state, defaults and rules follow the Kotlin;
/// comments name the Android function each part comes from.
final class CameraViewController: UIViewController, OverlayListener {
    // ---- views
    private let stage = UIView()
    private let live = LiveView(frame: .zero)
    private let overlay = OverlayView(frame: .zero)
    private let gateMsg = UILabel()
    private let header = UIView()
    private let doubleBtn = UIControl()
    private let doubleIcon = UIImageView()
    private let doubleLabel = makeLabel("Double exposure", T.medium(12), T.ivory)
    private let flashBtn = UIControl()
    private let flashIcon = UIImageView()
    private let flashAuto = makeLabel("A", T.semibold(7), T.amber)
    private let zoomRow = UIView()
    private var zoomChips: [(UILabel, CGFloat)] = []
    private let evDivider = UIView()
    private let evChip = makeLabel("EV", T.medium(12), T.ivory)
    private let evBar = UIView()
    private let evSlider = EvSlider()
    private let evValue = makeLabel("0.0", T.medium(12), T.amber)
    private let tabRow = UIView()
    private var tabs: [(UILabel, String)] = []
    private let selector = UIView()
    private let composeScroller = FadeScroller(fadeW: 36)
    private let lookScroller = FadeScroller(fadeW: 36)
    private var composeTiles: [Guide: TileView] = [:]
    private var lookTiles: [ArtMode: TileView] = [:]
    private let ctxArea = UIView()
    private let composeSub = UIView()
    private let lookControls = LookControlsView()
    private let shutterRow = UIView()
    private let thumb = UIImageView()
    private let importBtn = UIButton()
    private let shutter = UIControl()
    private let flipBtn = UIButton()
    private let settingsBtn = UIButton()
    private let toastLabel = UILabel()

    // ---- state (MainActivity's fields and defaults)
    private let prefs = UserDefaults.standard
    private var guide = Guide.THIRDS
    private var quadrant = 0
    private var triFlip = false
    private let align = 1
    private var front = false
    private enum Flash: Int { case off, on, auto }
    private var flashMode = Flash.off
    private var layer = "COMPOSE"
    private var art = ArtMode.OFF
    private var artState = ArtState(ArtMode.OFF.defaults, false)
    private var artValues: [Float] { get { artState.values } set { artState.values = newValue } }
    private var artParam = 0
    private var artSlot: Int { artParam < art.controls.count ? art.controls[artParam].slot : 0 }
    private var follow = true
    private var anchor: Int { get { prefs.integer(forKey: "anchor:\(guide.rawValue)") } set { prefs.set(newValue, forKey: "anchor:\(guide.rawValue)") } }
    private var tapFocus: CGPoint?
    private var tiltFollows: Bool { art == .TILT_SHIFT && followActive && Catalog.tiltGuides.contains(guide) }
    private var lookFollows: Bool { art == .TILT_SHIFT ? tiltFollows : followActive }
    private var followActive: Bool { follow && GuideShape.hasAnchors(guide) }
    private var liveSeed = Float.random(in: 0..<1000)
    private var double = false
    private var saveOriginal = true
    private var remember = false
    private var guideOpacity: CGFloat = 0.75
    private var evIndexEv: Float = 0
    private var deviceRot = 0
    private var insetTop: CGFloat = 0
    private var insetBottom: CGFloat = 0
    private var tiltSlide: CADisplayLink?
    private var shot: String? { ProcessInfo.processInfo.environment["CL_SHOT"] ?? UserDefaults.standard.string(forKey: "clShot") }

    private let camera = Camera()
    private var stillTexture: MTLTextureHolder?
    private var settingsVC: SettingsViewController?

    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // =========================================================== lifecycle (onCreate)
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = T.carbon
        saveOriginal = prefs.object(forKey: "saveOriginal") as? Bool ?? true
        remember = prefs.bool(forKey: "remember2")
        guideOpacity = CGFloat(prefs.object(forKey: "guideOpacity") as? Float ?? 0.75)
        // every launch starts fresh unless Settings › Remember my settings: Compose, Thirds, Original, sliders at 50%
        if !remember { for k in prefs.dictionaryRepresentation().keys where k.hasPrefix("art3:") { prefs.removeObject(forKey: k) } }
        layer = "COMPOSE"
        guide = remember ? (Guide(rawValue: prefs.string(forKey: "guide") ?? "") ?? .THIRDS) : .THIRDS
        quadrant = remember ? prefs.integer(forKey: "quadrant") : 0
        triFlip = remember ? prefs.bool(forKey: "triFlip") : false
        art = remember ? (ArtMode(rawValue: prefs.string(forKey: "art") ?? "") ?? .OFF) : .OFF
        artState = Art.loadState(prefs, art)
        follow = prefs.object(forKey: "follow2") as? Bool ?? true
        Haptics.enabled = prefs.object(forKey: "haptics") as? Bool ?? true
        if let s = shot { applyShot(s) }
        buildUi()
        overlay.squareGuide = art == .HOLGA
        overlay.guideOpacity = guideOpacity
        applyGuide(); applyArtUi(); applyLayer(); syncFlashBtn(); syncDoubleBtn()
        loadThumb()
        startCamera()
        NotificationCenter.default.addObserver(self, selector: #selector(resumed), name: UIApplication.didBecomeActiveNotification, object: nil)
        live.onLookError = { [weak self] m, msg in self?.toast("\(Catalog.looks.first { $0.mode == m }?.name ?? m.label) couldn't run on this phone's graphics: \(msg)") }
        if let s = shot { runScript(s) }
    }

    @objc private func resumed() {
        loadThumb()
        // allowed in Settings while away: start the camera now
        if gateMsg.isHidden == false && AVCaptureDevice.authorizationStatus(for: .video) == .authorized { gateMsg.isHidden = true; startCamera() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        insetTop = view.safeAreaInsets.top; insetBottom = view.safeAreaInsets.bottom
        relayout()
    }

    /// CI hook (`-clShot`), like Android's `-e fibShot`: sets screen state the same as tapping would.
    private func applyShot(_ s: String) {
        for part in s.components(separatedBy: ";") {
            let p = part.components(separatedBy: ":")
            switch p[0] {
            case "compose":
                layer = "COMPOSE"; if p.count > 1, let g = Guide(rawValue: p[1]) { guide = g }
                if p.count > 2, let x = Int(p[2]) { if guide == .SPIRAL { quadrant = x } else { triFlip = x == 1 } }
                follow = p.count > 3 && p[3] == "follow"
                if p.count > 4, let x = Int(p[4]) { anchor = x }
            case "look":
                layer = "ART"; follow = false
                art = p.count > 1 ? (ArtMode(rawValue: p[1]) ?? .OFF) : .OFF; artState = Art.loadState(prefs, art)
                artParam = p.count > 2 ? Int(p[2]) ?? 0 : 0
                if p.count > 3, let x = Int(p[3]) { artValues[5] = Float(x) }
                if p.count > 4, p[4] == "follow" { follow = true }
                if p.count > 5, let g = Guide(rawValue: p[5]) { guide = g }
                if p.count > 6, let x = Int(p[6]) { if guide == .SPIRAL { quadrant = x } else { triFlip = x == 1 } }
                if p.count > 7, let x = Int(p[7]) { anchor = x }
                // "setN": put the active control at N% (for the dial screenshots)
                if p.count > 8, let n = Int(p[8].replacingOccurrences(of: "set", with: "")), artParam < art.controls.count, art.controls[artParam].slot >= 0 {
                    artValues[art.controls[artParam].slot] = Float(n) / 100
                }
            default: break
            }
        }
    }

    private func save() {
        prefs.set(guide.rawValue, forKey: "guide"); prefs.set(quadrant, forKey: "quadrant"); prefs.set(triFlip, forKey: "triFlip")
        prefs.set(layer, forKey: "layer"); prefs.set(art.rawValue, forKey: "art"); prefs.set(follow, forKey: "follow2")
        prefs.set(Haptics.enabled, forKey: "haptics"); prefs.set(saveOriginal, forKey: "saveOriginal"); prefs.set(remember, forKey: "remember2")
        prefs.set(Float(guideOpacity), forKey: "guideOpacity"); prefs.set(evIndexEv, forKey: "ev")
    }

    // =========================================================== layout (buildUi)
    private func roundIcon(_ b: UIButton, _ icon: String, _ desc: String, _ action: Selector) {
        b.setImage(VectorIcon.image(icon, size: 24), for: .normal)
        b.backgroundColor = T.carbon; b.layer.cornerRadius = 22
        b.accessibilityLabel = desc
        b.addTarget(self, action: action, for: .touchUpInside)
    }

    private func buildUi() {
        stage.backgroundColor = .black; stage.clipsToBounds = true
        view.addSubview(stage)
        stage.addSubview(live)
        overlay.listener = self
        stage.addSubview(overlay)
        gateMsg.font = T.regular(14); gateMsg.textColor = T.subtle; gateMsg.numberOfLines = 0; gateMsg.textAlignment = .center; gateMsg.isHidden = true
        gateMsg.isUserInteractionEnabled = true
        gateMsg.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openAppSettings)))
        stage.addSubview(gateMsg)

        // header: Double exposure left, Flash right (border: Ivory 38% off, Amber on)
        view.addSubview(header)
        doubleBtn.backgroundColor = T.carbon; doubleBtn.layer.cornerRadius = 17; doubleBtn.layer.borderWidth = 1
        doubleBtn.addTarget(self, action: #selector(onDoubleBtn), for: .touchUpInside)
        doubleIcon.contentMode = .center
        doubleBtn.addSubview(doubleIcon); doubleBtn.addSubview(doubleLabel)
        header.addSubview(doubleBtn)
        flashBtn.backgroundColor = T.carbon; flashBtn.layer.cornerRadius = 16; flashBtn.layer.borderWidth = 1
        flashBtn.addTarget(self, action: #selector(cycleFlash), for: .touchUpInside)
        flashIcon.contentMode = .center
        flashBtn.addSubview(flashIcon); flashBtn.addSubview(flashAuto)
        header.addSubview(flashBtn)

        // zoom pill over the bottom of the viewfinder, EV chip at its end
        zoomRow.backgroundColor = T.graphite; zoomRow.layer.cornerRadius = 16; zoomRow.alpha = 0.85; zoomRow.isHidden = true
        view.addSubview(zoomRow)
        evDivider.backgroundColor = T.border
        evChip.textAlignment = .center; evChip.isUserInteractionEnabled = true
        evChip.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openEv)))
        buildEvBar()

        // tabs
        tabRow.backgroundColor = T.graphite; tabRow.layer.cornerRadius = 16
        for (key, name) in [("COMPOSE", "Compose"), ("ART", "Look")] {
            let l = makeLabel(name, T.medium(13), T.ivory); l.textAlignment = .center; l.isUserInteractionEnabled = true
            l.layer.cornerRadius = 14; l.layer.masksToBounds = true
            l.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapTab(_:))))
            l.accessibilityIdentifier = key
            tabRow.addSubview(l); tabs.append((l, key))
        }
        view.addSubview(tabRow)

        // selector: compositions or Looks (60×50 tiles, 8pt apart, 16pt padding)
        var x: CGFloat = 16
        for item in Catalog.guides {
            let t = TileView(art: Catalog.art(item.art), boxW: 60, boxH: 50, artRect: CGRect(x: 0, y: 0, width: 60, height: 50), radius: 4, fill: T.graphite, label: item.name, labelSize: 11, crop: false)
            t.accessibilityLabel = "\(item.name) guide"
            t.frame.origin = CGPoint(x: x, y: 0); x += 60 + 8
            t.addAction(UIAction { [weak self] _ in self?.pickGuide(item.guide) }, for: .touchUpInside)
            composeScroller.content.addSubview(t); composeTiles[item.guide] = t
        }
        composeScroller.tag = Int(x - 8 + 16)
        x = 16
        for item in Catalog.looks {
            let t = TileView(art: Catalog.art(item.art), boxW: 60, boxH: 50, artRect: CGRect(x: 0, y: 0, width: 60, height: 50), radius: 8, fill: nil, label: item.name, labelSize: 11, crop: true)
            t.accessibilityLabel = "\(item.name) look"
            t.frame.origin = CGPoint(x: x, y: 0); x += 60 + 8
            t.addAction(UIAction { [weak self] _ in self?.selectLook(item.mode) }, for: .touchUpInside)
            lookScroller.content.addSubview(t); lookTiles[item.mode] = t
        }
        lookScroller.tag = Int(x - 8 + 16)
        selector.addSubview(composeScroller); selector.addSubview(lookScroller)
        view.addSubview(selector)

        buildShutterRow()

        // contextual area: composition alternatives, or the Look's controls
        ctxArea.addSubview(composeSub)
        lookControls.onSelect = { [weak self] i in guard let s = self else { return }; s.artParam = i; s.applyArtUi(); if s.art.isFocusSlider(s.artSlot) { s.showMask() } }
        lookControls.onChoice = { [weak self] i in
            guard let s = self else { return }
            s.artValues[5] = Float(i)
            if s.art.isRandom(i) { s.liveSeed = Float.random(in: 0..<1000) }
            Art.saveState(s.prefs, s.art, s.artState); s.applyArtUi(); s.applyLiveArt()
        }
        lookControls.onReset = { [weak self] in
            guard let s = self else { return }
            s.artState = Art.resetState(s.prefs, s.art); Haptics.neutral(); s.applyArtUi(); s.applyLiveArt()
        }
        lookControls.slider.onChange = { [weak self] v in self?.onArtSlider(v) }
        lookControls.slider.onStop = { [weak self] in self?.overlay.fadeMask() }
        lookControls.onGuideToggle = { [weak self] on in
            guard let s = self else { return }
            s.tiltSlide?.invalidate(); s.tiltSlide = nil
            s.follow = on; s.tapFocus = nil; s.save()
            let st = s.artState, from1 = s.artValues[1], from3 = s.artValues[3]
            s.placeTiltOnGuide()
            s.syncFollow(); s.applyArtUi()
            if on && s.art == .TILT_SHIFT && (s.artValues[1] != from1 || s.artValues[3] != from3) { s.slideTilt(st, from1, from3) }
            s.applyLiveArt(); s.focusOnAnchor()
            if s.follow { s.showMask() }
        }
        ctxArea.addSubview(lookControls)
        view.addSubview(ctxArea)
        view.addSubview(evBar)

        toastLabel.font = T.regular(14); toastLabel.textColor = T.ivory; toastLabel.backgroundColor = T.graphite.withAlphaComponent(0.95)
        toastLabel.textAlignment = .center; toastLabel.numberOfLines = 0; toastLabel.layer.cornerRadius = 18; toastLabel.layer.masksToBounds = true; toastLabel.alpha = 0
        view.addSubview(toastLabel)
    }

    private func buildShutterRow() {
        shutterRow.backgroundColor = T.carbon
        thumb.contentMode = .scaleAspectFill; thumb.clipsToBounds = true; thumb.layer.cornerRadius = 10
        thumb.backgroundColor = T.graphite; thumb.layer.borderWidth = 1; thumb.layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor
        thumb.isUserInteractionEnabled = true; thumb.accessibilityLabel = "Edit the last photo"; thumb.accessibilityTraits = .button
        thumb.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapThumb)))
        shutterRow.addSubview(thumb)
        roundIcon(importBtn, "ic_import", "Crooked Light gallery", #selector(tapGallery))
        shutterRow.addSubview(importBtn)
        shutter.layer.borderWidth = 3; shutter.layer.borderColor = T.ivory.cgColor; shutter.layer.cornerRadius = 36
        let inner = UIView(frame: CGRect(x: 6, y: 6, width: 60, height: 60)); inner.backgroundColor = T.ivory; inner.layer.cornerRadius = 30; inner.isUserInteractionEnabled = false
        shutter.addSubview(inner); shutter.accessibilityLabel = "Take photo"; shutter.isAccessibilityElement = true; shutter.accessibilityTraits = .button
        shutter.addTarget(self, action: #selector(tapShutter), for: .touchUpInside)
        shutterRow.addSubview(shutter)
        roundIcon(flipBtn, "ic_flip", "Switch camera", #selector(tapFlip))
        shutterRow.addSubview(flipBtn)
        roundIcon(settingsBtn, "ic_settings", "Settings", #selector(openSettings))
        shutterRow.addSubview(settingsBtn)
        view.addSubview(shutterRow)
    }

    /// relayout(): the 3:4 viewfinder under the status bar, the controls block under it (tabs +12, selector +53,
    /// contextual area +128) and the shutter row ending at the home indicator area. Short screens first slide the
    /// viewfinder up under the status bar, and only then shrink it; tall screens give the extra to the contextual area.
    private func relayout() {
        let w = view.bounds.width, h = view.bounds.height
        guard w > 0, h > 0 else { return }
        let rowTop = h - insetBottom - 81
        let maxBottom = rowTop - 200
        let fullH = (w * 4 / 3).rounded()
        var vfTop = insetTop
        if vfTop + fullH > maxBottom { vfTop = max(0, maxBottom - fullH) }
        let vfH = max(200, min(fullH, maxBottom - vfTop))
        let vfBottom = vfTop + vfH
        stage.frame = CGRect(x: 0, y: vfTop, width: w, height: vfH)
        layoutFrame()
        let headTop = max(vfTop, insetTop) + 12
        header.frame = CGRect(x: 16, y: headTop, width: w - 32, height: 34)
        doubleLabel.sizeToFit()
        let dbw = 5 + 24 + 6 + doubleLabel.bounds.width + 12
        doubleBtn.frame = CGRect(x: 0, y: 0, width: dbw, height: 34)
        doubleIcon.frame = CGRect(x: 5, y: 5, width: 24, height: 24)
        doubleLabel.frame.origin = CGPoint(x: 35, y: (34 - doubleLabel.bounds.height) / 2)
        flashBtn.frame = CGRect(x: header.bounds.width - 32, y: 1, width: 32, height: 32)
        flashIcon.frame = flashBtn.bounds
        flashAuto.sizeToFit(); flashAuto.frame.origin = CGPoint(x: 32 - 6 - flashAuto.bounds.width, y: 32 - 5 - flashAuto.bounds.height)
        layoutZoom(vfBottom: vfBottom)
        tabRow.frame = CGRect(x: 16, y: vfBottom + 12, width: w - 32, height: 31)
        let tw = (tabRow.bounds.width - 4 - 8) / 2
        for (i, (l, _)) in tabs.enumerated() { l.frame = CGRect(x: 2 + CGFloat(i) * (tw + 8), y: 2, width: tw, height: 27) }
        selector.frame = CGRect(x: 0, y: vfBottom + 53, width: w, height: 65)
        for s in [composeScroller, lookScroller] { s.frame = selector.bounds; s.setContentWidth(CGFloat(s.tag)) }
        let ctxTop = vfBottom + 128
        let ctxH = max(0, rowTop + 12 - ctxTop)
        ctxArea.frame = CGRect(x: 16, y: ctxTop, width: w - 32, height: ctxH)
        lookControls.available = ctxH
        lookControls.frame = CGRect(x: 0, y: 0, width: w - 32, height: ctxH)
        layoutComposeSub()
        evBar.frame = CGRect(x: 16, y: vfBottom - 41, width: w - 32, height: 31)
        layoutEvBar()
        shutterRow.frame = CGRect(x: 0, y: rowTop, width: w, height: h - rowTop)
        let cx = w / 2
        thumb.frame = CGRect(x: 16, y: 26, width: 44, height: 44)
        importBtn.frame = CGRect(x: cx - 84 - 22, y: 26, width: 44, height: 44)
        shutter.frame = CGRect(x: cx - 36, y: 12, width: 72, height: 72)
        flipBtn.frame = CGRect(x: cx + 84 - 22, y: 26, width: 44, height: 44)
        settingsBtn.frame = CGRect(x: w - 60, y: 26, width: 44, height: 44)
        settingsVC?.view.frame = view.bounds
        view.bringSubviewToFront(shutterRow)   // the contextual area reaches 12pt into the shutter row; the row stays on top
        if layer == "ART", let t = lookTiles[art] { lookScroller.reveal(t, animated: false) }
        if layer == "COMPOSE", let t = composeTiles[guide] { composeScroller.reveal(t, animated: false) }
    }

    /// layoutFrame(): the camera feed is 3:4, letterboxed like the preview's FIT_CENTER.
    private func layoutFrame() {
        let w = stage.bounds.width, h = stage.bounds.height
        guard w > 0, h > 0 else { return }
        let aspect: CGFloat = 3.0 / 4.0
        let fw: CGFloat, fh: CGFloat
        if w / h > aspect { fh = h; fw = h * aspect } else { fw = w; fh = w / aspect }
        let fr = CGRect(x: (w - fw) / 2, y: (h - fh) / 2, width: fw, height: fh)
        overlay.frame = stage.bounds
        gateMsg.frame = stage.bounds.insetBy(dx: 32, dy: 0)
        if overlay.frameRect == fr { return }
        overlay.frameRect = fr
        live.frame = fr
        applyLiveArt()
        if art == .TILT_SHIFT { placeTiltOnGuide(); applyArtUi(); applyLiveArt() }
    }

    // =========================================================== layers
    @objc private func tapTab(_ g: UITapGestureRecognizer) {
        guard let l = g.view as? UILabel, let key = tabs.first(where: { $0.0 === l })?.1, key != layer else { return }
        layer = key; save(); applyLayer()
    }

    private func applyLayer() {
        for (l, key) in tabs {
            let on = key == layer
            l.textColor = on ? T.graphite : T.ivory
            l.font = on ? T.semibold(13) : T.medium(13)
            l.backgroundColor = on ? T.amber : .clear
        }
        let c = layer == "COMPOSE", a = layer == "ART"
        composeScroller.isHidden = !c; lookScroller.isHidden = !a
        composeSub.isHidden = !c; lookControls.isHidden = !a
        if c, let t = composeTiles[guide] { composeScroller.reveal(t, animated: false) }
        if a, let t = lookTiles[art] { lookScroller.reveal(t, animated: false) }
    }

    // =========================================================== compose (applyGuide)
    private func pickGuide(_ g: Guide) {
        guard guide != g else { return }
        guide = g; save(); applyGuide(); guideMoved()
    }

    private func applyGuide() {
        overlay.guide = guide; overlay.quadrant = quadrant; overlay.triFlip = triFlip; overlay.align = align
        overlay.guidesHidden = false
        for (g, t) in composeTiles { t.chosen = g == guide }
        composeSub.subviews.forEach { $0.removeFromSuperview() }
        let vars = Catalog.variants(guide)
        for (i, v) in vars.enumerated() {
            let sel = guide == .SPIRAL ? i == quadrant : (i == 1) == triFlip
            let t = TileView(art: Catalog.art(v.art), boxW: 48, boxH: 35, artRect: CGRect(x: 3, y: 1, width: 40, height: 33), radius: 4, fill: T.graphite, label: v.name, labelSize: 11, crop: false)
            t.chosen = sel; t.accessibilityLabel = v.name
            t.addAction(UIAction { [weak self] _ in
                guard let s = self else { return }
                if s.guide == .SPIRAL { s.quadrant = i } else { s.triFlip = i == 1 }
                s.save(); s.applyGuide(); s.guideMoved()
            }, for: .touchUpInside)
            composeSub.addSubview(t)
        }
        layoutComposeSub()
        syncFollow()
        overlay.setNeedsDisplay()
        applyLiveArt()
    }

    private func layoutComposeSub() {
        var x: CGFloat = 0
        for v in composeSub.subviews { v.frame.origin = CGPoint(x: x, y: 0); x += v.bounds.width + 8 }
        composeSub.frame = CGRect(x: 0, y: 0, width: max(0, x - 8), height: 35 + 2 + 11 * 1.2)
    }

    private func syncFollow() {
        lookControls.setGuide(guideRow())
        overlay.selectedAnchor = followActive ? anchor : -1
    }

    /// Focus on guide's row for the current Look and guide; nil where the Look has no focus region.
    private func guideRow() -> LookControlsView.GuideRow? {
        if !art.follows { return nil }
        let tilt = art == .TILT_SHIFT
        let anchors = GuideShape.hasAnchors(guide)
        let ok = anchors && (!tilt || Catalog.tiltGuides.contains(guide))
        let name = Catalog.guides.first { $0.guide == guide }?.name ?? ""
        let line: String
        if !anchors { line = "Pick a guide in Compose to use this" }
        else if !ok { line = "Pick a guide with lines in Compose to use this" }
        else if follow && tilt { line = "Band sits on the \(name) line" }
        else if follow { line = "Sharp spot sits on the \(name) point" }
        else if tilt { line = "Band stays where you set it" }
        else { line = "Sharp spot follows your tap" }
        return .init(on: follow, available: ok, line: line)
    }

    /// The band's slide onto the guide when Focus on guide turns on (450 ms, decelerating).
    private var slideFrom = (Float(0), Float(0)), slideTo = (Float(0), Float(0)), slideStart: CFTimeInterval = 0
    private weak var slideState: ArtState?
    private func slideTilt(_ st: ArtState, _ from1: Float, _ from3: Float) {
        slideTo = (artValues[1], artValues[3]); slideFrom = (from1, from3); slideState = st
        artValues[1] = from1; artValues[3] = from3
        slideStart = CACurrentMediaTime()
        tiltSlide = CADisplayLink(target: self, selector: #selector(slideStep)); tiltSlide?.add(to: .main, forMode: .common)
    }
    @objc private func slideStep() {
        guard let st = slideState, st === artState else { tiltSlide?.invalidate(); tiltSlide = nil; return }
        let x = min(1, Float((CACurrentMediaTime() - slideStart) / 0.45))
        let t = 1 - (1 - x) * (1 - x)   // DecelerateInterpolator
        st.values[1] = slideFrom.0 + (slideTo.0 - slideFrom.0) * t; st.values[3] = slideFrom.1 + (slideTo.1 - slideFrom.1) * t
        applyLiveArt(); showMask()
        if x >= 1 { tiltSlide?.invalidate(); tiltSlide = nil; st.values[1] = slideTo.0; st.values[3] = slideTo.1; applyArtUi(); applyLiveArt() }
    }

    // =========================================================== looks
    private func selectLook(_ m: ArtMode) {
        if m == art { return }
        // Crooked Light GL (Lissy, 6 Dec): choosing a different Look turns Focus on guide off
        tiltSlide?.invalidate(); tiltSlide = nil; follow = false
        art = m; artState = Art.loadState(prefs, m); artParam = 0
        placeTiltOnGuide()
        overlay.squareGuide = art == .HOLGA; overlay.setNeedsDisplay()
        save(); syncFollow(); applyArtUi(); applyLiveArt()
        if let t = lookTiles[m] { lookScroller.reveal(t) }
    }

    private func applyArtUi() {
        for (m, t) in lookTiles { t.chosen = m == art }
        artParam = min(max(artParam, 0), max(art.controls.count - 1, 0))
        lookControls.setGuide(guideRow())
        lookControls.bind(art, artValues, artParam)
    }

    private func onArtSlider(_ v: Float) {
        if tiltFollows && artSlot == 1 { manualTilt() }
        artValues[artSlot] = v
        if tiltFollows && artSlot == 3, let g = guideCtx(), let a = Focus.linked(g) { placeTilt(a.u, a.v, nil) }
        Art.saveState(prefs, art, artState)
        lookControls.setValue(v)
        applyLiveArt()
        if art.isFocusSlider(artSlot) { showMask() }
    }

    private func placeTilt(_ u: Float, _ v: Float, _ angle: Float?) {
        let fr = overlay.frameRect
        if fr.isEmpty { return }
        if var t = angle {
            while t > 1.5707964 { t -= 3.1415927 }; while t < -1.5707964 { t += 3.1415927 }
            artValues[3] = min(max(t / 1.5707964 + 0.5, 0), 1)
        }
        let ang = (artValues[3] - 0.5) * 1.5707964
        artValues[1] = Focus.tiltFocusThrough(u, v, ang, Float(fr.width / fr.height))
        Art.saveState(prefs, art, artState)
    }

    private func placeTiltOnGuide() {
        if !tiltFollows { return }
        guard let g = guideCtx(), let a = Focus.linked(g) else { return }
        placeTilt(a.u, a.v, a.angle)
    }

    private func guideCtx() -> GuideCtx? {
        let fr = overlay.frameRect
        if fr.isEmpty { return nil }
        return GuideCtx(guide: guide, quadrant: quadrant, triFlip: triFlip, anchor: anchor, frame: fr, guideFrame: overlay.guideFrame)
    }

    private func liveMask() -> FocusMask {
        let fr = overlay.frameRect
        return Focus.resolve(art, artValues, follow: followActive, guideCtx(), subject: nil, tap: tapFocus, aspect: fr.isEmpty ? 0.75 : Float(fr.width / fr.height))
    }

    private func guideMoved() {
        tapFocus = nil
        placeTiltOnGuide()
        focusOnAnchor()
        syncFollow()
        if art != .OFF && art.follows && followActive { applyLiveArt(); showMask() }
        if art == .TILT_SHIFT { applyArtUi() }
    }

    private func showMask() {
        if art == .OFF { return }
        let m = liveMask()
        if m.type == 0 || (m.strength <= 0 && art != .TILT_SHIFT) { return }
        overlay.showMask(m)
    }

    /// The Look runs on the live picture, so the viewfinder shows the finished look (applyLiveGl).
    private func applyLiveArt() {
        let on = art != .OFF && !overlay.frameRect.isEmpty
        var p = live.params
        p.mode = on ? art : .OFF
        p.raw = artValues
        p.seed = liveSeed
        p.mask = on ? liveMask() : FocusMask()
        p.mirror = front && Camera.available
        live.params = p
    }

    private func manualTilt() {
        follow = false; save(); syncFollow()
        toast("Focus on guide off: the band is yours to move")
    }

    // =========================================================== gestures
    func onSubjectTap(_ p: CGPoint) {
        let fr = overlay.frameRect
        guard fr.contains(p) else { return }
        focusAtPoint(p)
        if lookFollows { focusOnAnchor() } else { requestFocus(p) }
    }

    private func focusOnAnchor() {
        guard lookFollows else { return }
        let gf = overlay.guideFrame
        if gf.isEmpty { return }
        let sh = GuideShape.build(guide, Box(Float(gf.minX), Float(gf.minY), Float(gf.maxX), Float(gf.maxY)), quadrant, triFlip, false, align)
        guard !sh.anchors.isEmpty else { return }
        let a = sh.anchors[min(max(anchor, 0), sh.anchors.count - 1)]
        requestFocus(CGPoint(x: CGFloat(a.p.x), y: CGFloat(a.p.y)))
    }

    private func requestFocus(_ p: CGPoint) {
        overlay.showFocus(p)
        guard Camera.available else { overlay.focusResult(nil); return }
        let fr = overlay.frameRect
        camera.focus(at: CGPoint(x: (p.x - fr.minX) / fr.width, y: (p.y - fr.minY) / fr.height)) { [weak self] ok in self?.overlay.focusResult(ok) }
    }

    func onDoubleTap() {
        switch guide {
        case .SPIRAL: quadrant = (quadrant + 1) % 4; save(); applyGuide()
        case .TRIANGLES: triFlip.toggle(); save(); applyGuide()
        default: break
        }
    }

    func onFocusDrag(_ dy: CGFloat) -> Bool {
        if layer != "ART" || art != .TILT_SHIFT || overlay.frameRect.isEmpty { return false }
        if tiltFollows { manualTilt() }
        artValues[1] = min(max(artValues[1] + Float(dy / overlay.frameRect.height), 0), 1)
        if artSlot == 1 { applyArtUi() }
        Art.saveState(prefs, art, artState); applyLiveArt(); showMask()
        return true
    }
    func onFocusDragEnd() { overlay.fadeMask() }

    func onPinch(_ factor: CGFloat) {
        if layer == "ART" && art == .TILT_SHIFT { return }
        guard Camera.available else { return }
        camera.setZoom(min(max(camera.zoomRatio * factor, camera.zoomMin), camera.zoomMax))
    }

    /// focusAt(): where a tap puts the Look's simulated sharp region.
    private func focusAtPoint(_ p: CGPoint) {
        let fr = overlay.frameRect
        if fr.isEmpty { return }
        let uv = CGPoint(x: (p.x - fr.minX) / fr.width, y: (p.y - fr.minY) / fr.height)
        if lookFollows {
            tapFocus = nil
            let gf = overlay.guideFrame
            let sh = GuideShape.build(guide, Box(Float(gf.minX), Float(gf.minY), Float(gf.maxX), Float(gf.maxY)), quadrant, triFlip, false, align)
            if sh.anchors.count > 1 {
                let best = GuideShape.nearest(sh, Pt(Float(p.x), Float(p.y)))
                if best >= 0 && best != anchor { anchor = best }
                syncFollow(); placeTiltOnGuide()
            }
        } else if art == .TILT_SHIFT {
            placeTilt(Float(uv.x), Float(uv.y), nil); tapFocus = nil
        } else { tapFocus = uv }
        applyLiveArt(); applyArtUi(); showMask()
    }

    // =========================================================== camera
    private func startCamera() {
        guard Camera.available else { startDemo(); return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: bindCamera()
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { ok ? self.bindCamera() : self.cameraRefused() } }
        default: cameraRefused()
        }
    }

    private func bindCamera() {
        gateMsg.isHidden = true
        camera.onFrame = { [weak self] pb in self?.live.enqueue(pb) }
        camera.onZoom = { [weak self] z in self?.syncZoom(z) }
        camera.onReady = { [weak self] in self?.buildZoomChips(); self?.focusOnAnchor() }
        camera.start(front: front)
    }

    /// Simulator / CI: no camera, so a still picture plays the camera's part (the street fixture by default).
    private func startDemo() {
        guard let img = demoImage(), let dev = live.device else { return }
        let (px, w, h) = PhotoRenderer.rgba(img)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead]
        guard let t = dev.makeTexture(descriptor: d) else { return }
        px.withUnsafeBytes { p in t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: p.baseAddress!, bytesPerRow: w * 4) }
        stillTexture = MTLTextureHolder(t)
        live.enqueue(still: t)
        buildZoomChips(demo: true)
    }

    private func demoImage() -> CGImage? {
        guard let url = Bundle.main.url(forResource: "street", withExtension: "png"), let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private func cameraRefused() {
        gateMsg.text = "Crooked Light needs the camera to take photos.\n\nTap to allow it in Settings → Crooked Light → Camera."
        gateMsg.isHidden = false
    }

    @objc private func openAppSettings() { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }

    // ---- zoom (zoomStops / buildZoomChips / syncZoomChips)
    private func zoomLabel(_ z: CGFloat) -> String {
        if z < 1 { return String(format: "%.1f×", z).replacingOccurrences(of: "0.", with: ".") }
        if abs(z - z.rounded()) < 0.05 { return "\(Int(z.rounded()))×" }
        return String(format: "%.1f×", z)
    }

    private func zoomStops(demo: Bool) -> [CGFloat] {
        if demo { return [0.5, 1, 2, 5] }
        var out: [CGFloat] = []
        let zmin = camera.zoomMin, zmax = camera.zoomMax
        if zmin < 0.95 { out.append(zmin) }
        out.append(1)
        if zmax >= 2 { out.append(2) }
        for r in camera.lensStops where r > 2.5 && r <= zmax + 0.01 { out.append(abs(r - r.rounded()) < 0.35 ? r.rounded() : r) }
        var seen = Set<CGFloat>(); return out.filter { seen.insert($0).inserted }
    }

    private var demoZoom: CGFloat = 1
    private func buildZoomChips(demo: Bool = false) {
        zoomRow.subviews.forEach { $0.removeFromSuperview() }
        zoomChips = []
        let stops = zoomStops(demo: demo)
        for s in (stops.count < 2 ? [] : stops) {
            let l = makeLabel(zoomLabel(s), T.medium(12), T.ivory); l.textAlignment = .center; l.isUserInteractionEnabled = true
            l.layer.cornerRadius = 13.5; l.layer.masksToBounds = true
            l.accessibilityLabel = "Zoom \(zoomLabel(s))"
            l.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapZoom(_:))))
            zoomRow.addSubview(l); zoomChips.append((l, s))
        }
        zoomRow.addSubview(evDivider); zoomRow.addSubview(evChip)
        evDivider.isHidden = zoomChips.isEmpty
        zoomRow.isHidden = !evBar.isHidden
        syncZoom(demo ? demoZoom : camera.zoomRatio)
        view.setNeedsLayout()
    }

    @objc private func tapZoom(_ g: UITapGestureRecognizer) {
        guard let l = g.view as? UILabel, let s = zoomChips.first(where: { $0.0 === l })?.1 else { return }
        if Camera.available { camera.setZoom(s) } else { demoZoom = s; syncZoom(s) }
    }

    private func syncZoom(_ z: CGFloat) {
        var active: UILabel? = nil
        for (l, s) in zoomChips where s <= z + 0.02 { active = l }
        if active == nil { active = zoomChips.first?.0 }
        for (l, s) in zoomChips {
            let on = l === active
            l.text = on && abs(s - z) > 0.04 ? zoomLabel(z) : zoomLabel(s)
            l.textColor = on ? T.graphite : T.ivory
            l.font = on ? T.semibold(12) : T.medium(12)
            l.backgroundColor = on ? T.amber : .clear
        }
    }

    private func layoutZoom(vfBottom: CGFloat) {
        var x: CGFloat = 8
        for (i, (l, _)) in zoomChips.enumerated() { if i > 0 { x += 8 }; l.frame = CGRect(x: x, y: 2, width: 44, height: 27); x += 44 }
        if !evDivider.isHidden { x += 6; evDivider.frame = CGRect(x: x, y: 7, width: 1, height: 17); x += 1 }
        evChip.sizeToFit()
        let cw = max(38, evChip.bounds.width + 10)
        evChip.frame = CGRect(x: x, y: 2, width: cw, height: 27); x += cw
        let w = x + 8
        zoomRow.frame = CGRect(x: (view.bounds.width - w) / 2, y: vfBottom - 41, width: w, height: 31)
    }

    // ---- exposure (buildEvBar / openEv / closeEv)
    private func buildEvBar() {
        evBar.backgroundColor = T.graphite.withAlphaComponent(0.85); evBar.layer.cornerRadius = 16; evBar.isHidden = true
        evSlider.onChange = { [weak self] ev in self?.setEv(ev) }
        evSlider.onDoubleTap = { [weak self] in self?.setEv(0) }
        evValue.textAlignment = .center; evValue.isUserInteractionEnabled = true
        evValue.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(evZero)))
        let close = UIButton(); close.setImage(VectorIcon.image("ic_close", size: 18), for: .normal); close.accessibilityLabel = "Close exposure"
        close.addTarget(self, action: #selector(closeEv), for: .touchUpInside); close.tag = 7
        for v in [evValue, evSlider, close] as [UIView] { evBar.addSubview(v) }
    }
    private func layoutEvBar() {
        let w = evBar.bounds.width
        evValue.frame = CGRect(x: 8, y: 2, width: 48, height: 27)
        evSlider.frame = CGRect(x: 64, y: 0, width: w - 64 - 44, height: 31)
        evBar.viewWithTag(7)?.frame = CGRect(x: w - 40, y: 0, width: 36, height: 31)
    }
    private var evCloser: Timer?
    @objc private func openEv() { evBar.isHidden = false; zoomRow.isHidden = true; scheduleEvClose() }
    @objc private func closeEv() { evBar.isHidden = true; zoomRow.isHidden = false; evCloser?.invalidate() }
    @objc private func evZero() { setEv(0) }
    private func scheduleEvClose() { if shot != nil { return }; evCloser?.invalidate(); evCloser = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in self?.closeEv() } }
    private func setEv(_ ev: Float) {
        let step: Float = 1.0 / 3.0   // iPhones take any bias; the dial snaps to thirds like most Android cameras
        let r = Camera.available ? camera.evRange : (-2, 2)
        let v = min(max((ev / step).rounded() * step, max(-2, r.0)), min(2, r.1))
        evIndexEv = v; evSlider.ev = v
        let txt = String(format: "%+.1f", v).replacingOccurrences(of: "+0.0", with: "0.0").replacingOccurrences(of: "-0.0", with: "0.0").replacingOccurrences(of: "-", with: "−")
        evValue.text = txt
        evChip.text = abs(v) < 0.01 ? "EV" : txt
        evChip.textColor = abs(v) < 0.01 ? T.ivory : T.amber
        if Camera.available { camera.setEv(v) }
        scheduleEvClose(); view.setNeedsLayout()
    }

    // ---- double exposure, flash (header buttons)
    private func setActive(_ v: UIView, _ icon: UIImageView, _ iconName: String, _ on: Bool) {
        v.layer.borderColor = (on ? T.amber : T.ivory.withAlphaComponent(0.38)).cgColor
        icon.image = VectorIcon.image(iconName, size: 24, tint: on ? T.amber : T.ivory)
    }
    private func syncDoubleBtn() {
        setActive(doubleBtn, doubleIcon, "ic_double", double)
        doubleLabel.textColor = double ? T.amber : T.ivory
        doubleLabel.text = double ? "1 of 2" : "Double exposure"
        doubleBtn.accessibilityLabel = double ? "Double exposure on" : "Double exposure off"
        view.setNeedsLayout()
    }
    @objc private func onDoubleBtn() {
        toast("Double exposure arrives in the next pass")
    }
    private func flashText() -> String {
        switch flashMode { case .off: return "Flash off"; case .auto: return "Flash auto"; case .on: return front ? "Screen flash on" : "Flash on" }
    }
    private func syncFlashBtn() {
        setActive(flashBtn, flashIcon, "ic_flash", flashMode != .off)
        flashAuto.isHidden = flashMode != .auto
        flashBtn.accessibilityLabel = flashText()
    }
    @objc private func cycleFlash() {
        if !front && Camera.available && !camera.hasFlash { toast("This camera has no flash"); return }
        if front { flashMode = flashMode == .on ? .off : .on }
        else { flashMode = flashMode == .off ? .on : (flashMode == .on ? .auto : .off) }
        syncFlashBtn(); Haptics.neutral(); toast(flashText())
    }

    @objc private func tapFlip() {
        front.toggle()
        if front && flashMode == .auto { flashMode = .off; syncFlashBtn() }
        tapFocus = nil
        if Camera.available { camera.start(front: front) }
        applyLiveArt()
    }

    // =========================================================== capture
    @objc private func tapShutter() { capture() }

    private func capture() {
        UIView.animate(withDuration: 0.07, animations: { self.shutter.transform = CGAffineTransform(scaleX: 0.9, y: 0.9) }) { _ in
            UIView.animate(withDuration: 0.09) { self.shutter.transform = .identity } }
        UIView.animate(withDuration: 0.06, animations: { self.stage.alpha = 0.35 }) { _ in UIView.animate(withDuration: 0.16) { self.stage.alpha = 1 } }
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyyMMdd_HHmmss"
        let name = "FIB_" + df.string(from: Date())
        let fr = overlay.frameRect
        let recipe: Recipe? = art != .OFF ? Recipe(mode: art, values: artValues, seed: liveSeed, follow: followActive, mask: Focus.toPhoto(liveMask(), deviceRot, Float(fr.width / fr.height))) : nil
        let tags = Xmp.Capture(look: recipe != nil ? Xmp.lookName(art) : Xmp.OFF, composition: Xmp.guideName(guide), variant: Xmp.variantName(guide, quadrant, triFlip))
        NSLog("CL SHOT frame=\(fr) look=\(art.rawValue) mask=\(liveMask().encode()) values=\(artValues)")
        let keepOriginal = saveOriginal
        let finish: (Data) -> Void = { [weak self] jpeg in
            guard let s = self else { return }
            if recipe != nil { s.liveSeed = Float.random(in: 0..<1000); s.applyLiveArt() }   // fresh leaks and grain for the next frame
            PhotoStore.shared.ensureAccess { ok in
                guard ok else { s.toast("Crooked Light can't save: allow Photos access in Settings."); return }
                DispatchQueue.global(qos: .userInitiated).async { s.saveShot(jpeg, name: name, recipe: recipe, tags: tags, keepOriginal: keepOriginal) }
            }
        }
        if Camera.available {
            let torch = !front && flashMode != .off && camera.hasFlash && (flashMode == .on || camera.sceneLuma < 0.25)
            let shoot = {
                self.camera.takePhoto(rotation: self.deviceRot, mirror: self.front) { r in
                    if torch { self.camera.torch(false) }
                    switch r { case .success(let d): finish(d); case .failure(let e): self.toast("Couldn't save: \(e.localizedDescription)") }
                }
            }
            if torch { camera.torch(true); DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: shoot) } else { shoot() }
        } else if let img = demoImage(), let d = CameraViewController.jpeg(img, quality: 0.95) {
            finish(d)
        }
    }

    /// The original as captured (tagged), then the Look copy rendered from it at full size (saveArtCopy).
    private func saveShot(_ jpeg0: Data, name: String, recipe: Recipe?, tags: Xmp.Capture, keepOriginal: Bool) {
        let store = PhotoStore.shared
        var shot = PhotoStore.Shot(name: name, original: nil, copy: nil, date: Date())
        do {
            let original = Xmp.write(jpeg0, tags.fields() + [(Xmp.APPLIED_LOOK, Xmp.OFF)]) ?? jpeg0
            shot.original = try store.save(original, name: name)
            store.record(shot)
            if let r = recipe {
                guard let src = CameraViewController.upright(original) else { throw NSError(domain: "CrookedLight", code: 30) }
                let out = try PhotoRenderer.shared.render(src, r)
                guard let j = CameraViewController.jpeg(out, quality: 0.95) else { throw NSError(domain: "CrookedLight", code: 31) }
                let tagged = Xmp.write(j, tags.fields() + [(Xmp.APPLIED_LOOK, Xmp.lookName(r.mode))]) ?? j
                shot.copy = try store.save(tagged, name: "\(name)_\(r.mode.fileTag)")
                if !keepOriginal, let o = shot.original {
                    store.delete([o]) { ok in if ok { shot.original = nil; store.record(shot); self.loadThumb() } }
                }
                store.record(shot)
            }
            DispatchQueue.main.async { self.loadThumb() }
        } catch {
            DispatchQueue.main.async { self.toast(shot.original != nil ? "Saved the original; the art copy failed: \(error.localizedDescription)" : "Couldn't save: \(error.localizedDescription)") }
        }
    }

    /// JPEG bytes decoded upright (EXIF orientation applied).
    static func upright(_ jpeg: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(w, h), kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func jpeg(_ img: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    // =========================================================== the last photo
    private func loadThumb() {
        guard let s = PhotoStore.shared.live().first, let id = s.shown else { thumb.image = nil; return }
        PhotoStore.shared.image(id, size: CGSize(width: 240, height: 240)) { [weak self] img in self?.thumb.image = img }
    }

    @objc private func tapThumb() {
        let shots = PhotoStore.shared.live()
        if shots.isEmpty { tapGallery(); return }
        let v = ViewerViewController(shots: shots, at: 0)
        v.onClose = { [weak self] in self?.loadThumb() }
        v.modalPresentationStyle = .fullScreen
        present(v, animated: false)
    }

    @objc private func tapGallery() { toast("The gallery grid arrives in the next pass") }

    @objc private func openSettings() {
        let s = SettingsViewController(saveOriginal: saveOriginal, remember: remember, guideOpacity: guideOpacity)
        s.onChange = { [weak self] so, rem, op, hap in
            guard let me = self else { return }
            me.saveOriginal = so; me.remember = rem; me.guideOpacity = op; Haptics.enabled = hap
            me.overlay.guideOpacity = op; me.save()
        }
        s.onReset = {
            // confirmReset: every preference goes except the photo list (and Android's "art:" recipe keys), then the screen restarts
            let d = UserDefaults.standard
            for k in d.dictionaryRepresentation().keys where k != PhotoStore.key && !k.hasPrefix("art:") && k != "clShot" { d.removeObject(forKey: k) }
            Haptics.enabled = true
            if let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first {
                w.rootViewController = CameraViewController()
            }
        }
        s.onClose = { [weak self] in self?.settingsVC?.view.removeFromSuperview(); self?.settingsVC?.removeFromParent(); self?.settingsVC = nil }
        addChild(s); s.view.frame = view.bounds; view.addSubview(s.view); s.didMove(toParent: self)
        settingsVC = s
    }

    // =========================================================== messages
    private func toast(_ s: String) {
        toastLabel.text = s
        let w = min(view.bounds.width - 48, (s as NSString).size(withAttributes: [.font: toastLabel.font!]).width + 32)
        let h = toastLabel.sizeThatFits(CGSize(width: w - 32, height: 200)).height + 18
        toastLabel.frame = CGRect(x: (view.bounds.width - w) / 2, y: shutterRow.frame.minY - h - 16, width: w, height: max(36, h))
        view.bringSubviewToFront(toastLabel)
        toastLabel.layer.removeAllAnimations()
        UIView.animate(withDuration: 0.15) { self.toastLabel.alpha = 1 }
        UIView.animate(withDuration: 0.25, delay: 2.0, options: [], animations: { self.toastLabel.alpha = 0 })
    }

    // =========================================================== CI script (`-clShot`)
    /// Extra steps after the state is set: `capture` takes a photo, `viewer` opens the last one, `settings` opens Settings.
    private func runScript(_ s: String) {
        let parts = s.components(separatedBy: ";")
        var t = 2.0
        for p in parts {
            switch p {
            case "capture": DispatchQueue.main.asyncAfter(deadline: .now() + t) { self.capture() }; t += 5
            case "viewer": DispatchQueue.main.asyncAfter(deadline: .now() + t) { self.tapThumb() }; t += 2
            case "settings": DispatchQueue.main.asyncAfter(deadline: .now() + t) { self.openSettings() }; t += 1
            case "mask": DispatchQueue.main.asyncAfter(deadline: .now() + t) { self.showMask() }
            default: break
            }
        }
    }
}

/// Keeps a Metal texture alive without exposing Metal to every caller.
final class MTLTextureHolder { let texture: MTLTexture; init(_ t: MTLTexture) { texture = t } }
