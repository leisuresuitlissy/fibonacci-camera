import UIKit

/// Port of Android 1016 LookControls (GL layout): the Look's adjustments as a scrolling row of names with the active
/// one in Amber, a divider and Reset all, one slider with its value, and on the Depth tab the Focus on guide row.
/// Crooked Light GL (Lissy, 7 Dec): every tab uses the Depth tab's layout, so tabs, Reset all and the slider sit at
/// the same heights on every tab, and the space under the slider is kept for Focus on guide (empty on other tabs).
/// A Leaks / Colour shift row goes into that space.
final class LookControlsView: UIView {
    struct GuideRow { let on: Bool; let available: Bool; let line: String }

    var onSelect: ((Int) -> Void)?
    var onChoice: ((Int) -> Void)?
    var onReset: (() -> Void)?
    var onGuideToggle: ((Bool) -> Void)?
    let slider = ValueSlider()
    /// The height this block may use (set by the screen layout).
    var available: CGFloat = .greatestFiniteMagnitude { didSet { place() } }

    private static let GUIDE_ROW: CGFloat = 53
    private let names = FadeScroller(fadeW: 24)
    private var nameLabels: [UILabel] = []
    private let divider = UIView()
    private let reset = PillButton(icon: "ic_reset_ev", title: "Reset all")
    private let choices = UIView()
    private var choiceLabels: [UILabel] = []
    private let value = makeLabel("", T.medium(12), T.amber, spacing: 0.08)
    private let empty = makeLabel("No Look applied", T.medium(11), T.ivory)
    private let guideLine = UIView()
    private let guideRow = UIView()
    private let guideIcon = UIImageView()
    private let guideLabel = makeLabel("Focus on guide", T.medium(11), T.ivory, caps: true)
    private let guideState = makeLabel("", T.regular(11), T.subtle)
    private let guideSwitch = SwitchView()
    private var guide: GuideRow?
    private var mode = ArtMode.OFF
    private var active = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = T.carbon
        divider.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        value.textAlignment = .right
        empty.textAlignment = .center
        guideLine.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        guideState.lineBreakMode = .byTruncatingTail
        reset.addTarget(self, action: #selector(tapReset), for: .touchUpInside)
        reset.accessibilityLabel = "Reset all settings for this Look"
        guideSwitch.onToggle = { [weak self] v in self?.onGuideToggle?(v) }
        guideSwitch.accessibilityLabel = "Focus on guide"
        for v in [names, divider, reset, choices, slider, value, empty, guideLine, guideRow] as [UIView] { addSubview(v) }
        for v in [guideIcon, guideLabel, guideState, guideSwitch] as [UIView] { guideRow.addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapReset() { onReset?() }

    func setGuide(_ g: GuideRow?) {
        guide = g
        if let g = g {
            let c = g.on && g.available ? T.amber : T.ivory
            guideIcon.image = VectorIcon.image("ic_link", size: 12, tint: c)
            guideLabel.textColor = c
            guideState.text = g.line
            guideSwitch.checked = g.on && g.available
            guideSwitch.isEnabled = g.available
            guideRow.alpha = g.available ? 1 : 0.4
            guideSwitch.accessibilityLabel = !g.available ? "Focus on guide, not available for this guide" : (g.on ? "Focus on guide on" : "Focus on guide off")
        }
        place()
    }

    private func guideShown() -> Bool {
        guard active < mode.controls.count else { return false }
        return guide != nil && mode.follows && mode.controls[active].slot == mode.depthSlot && empty.isHidden
    }

    func bind(_ mode: ArtMode, _ v: [Float], _ active: Int) {
        let rebuilt = mode != self.mode || nameLabels.isEmpty
        self.mode = mode; self.active = active
        let off = mode == .OFF || mode.controls.isEmpty
        empty.isHidden = !off
        for x in [names, divider, reset, slider, value] as [UIView] { x.isHidden = off }
        if off { choices.isHidden = true; place(); return }
        if rebuilt {
            nameLabels.forEach { $0.removeFromSuperview() }
            nameLabels = mode.controls.enumerated().map { (i, c) in
                let l = makeLabel(c.label, T.medium(11), T.ivory, caps: true)
                l.isUserInteractionEnabled = true; l.tag = i
                l.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapName(_:))))
                names.content.addSubview(l)
                return l
            }
            names.contentOffset = .zero
        }
        for (i, l) in nameLabels.enumerated() {
            l.textColor = i == active ? T.amber : T.ivory
            l.font = i == active ? T.semibold(11) : T.medium(11)
            l.setText(mode.controls[i].label.uppercased())
        }
        layoutNames()
        if active < nameLabels.count { names.reveal(nameLabels[active], animated: !rebuilt) }
        let d0 = mode.defaults
        let changed = d0.indices.contains { abs((($0 < v.count) ? v[$0] : d0[$0]) - d0[$0]) > 0.001 }
        reset.isEnabled = changed; reset.alpha = changed ? 1 : 0.4

        let c = mode.controls[active]
        let variation = min(max(Int((v.count > 5 ? v[5] : 0).rounded()), 0), max(mode.variations.count - 1, 0))
        if c.choices {
            choices.isHidden = false
            choiceLabels.forEach { $0.removeFromSuperview() }
            var x: CGFloat = 0
            choiceLabels = mode.variations.enumerated().map { (i, name) in
                let l = makeLabel(name, i == variation ? T.semibold(11) : T.medium(11), i == variation ? T.amber : T.ivory, caps: true)
                l.isUserInteractionEnabled = true; l.tag = i
                l.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapChoice(_:))))
                l.sizeToFit(); l.frame = CGRect(x: x, y: 0, width: l.bounds.width, height: 26); x += l.bounds.width + 14
                choices.addSubview(l)
                return l
            }
        } else { choices.isHidden = true }

        if c.slot < 0 { slider.isHidden = true; value.isHidden = true }
        else {
            let dormant = c.choices && variation < mode.variations.count && mode.variations[variation] == "OFF"
            slider.enabledLook = !dormant
            slider.locked = false
            slider.value = v[c.slot]
            value.alpha = dormant ? 0.4 : 1
            setValue(dormant ? 0 : v[c.slot])
        }
        place()
    }

    @objc private func tapName(_ g: UITapGestureRecognizer) { if let i = g.view?.tag { onSelect?(i) } }
    @objc private func tapChoice(_ g: UITapGestureRecognizer) { if let i = g.view?.tag { onChoice?(i) } }

    func setValue(_ f: Float) {
        guard active < mode.controls.count else { return }
        let c = mode.controls[active]
        value.setText(c.degrees ? "\(Int(((f - 0.5) * 90).rounded()))°" : "\(Int((f * 100).rounded()))", spacing: 0.08)
    }

    private func layoutNames() {
        var x: CGFloat = 0
        for (i, l) in nameLabels.enumerated() {
            if i > 0 { x += 14 }
            l.sizeToFit(); l.frame = CGRect(x: x, y: 0, width: l.bounds.width, height: 32); x += l.bounds.width
        }
        names.setContentWidth(x)
    }

    override func layoutSubviews() { super.layoutSubviews(); place() }

    /// The panel's height on the Depth tab (its height on every tab).
    static var depthTab: CGFloat { 4 + 32 + 6 + 18 + 12 + GUIDE_ROW - 8 }

    private func place() {
        let wd = bounds.width
        guard wd > 0 else { return }
        let showGuide = guideShown()
        guideLine.isHidden = !showGuide; guideRow.isHidden = !showGuide
        if !empty.isHidden { empty.frame = CGRect(x: 0, y: 0, width: wd, height: 72); return }
        let compact = LookControlsView.depthTab > available
        let top: CGFloat = compact ? 0 : 4
        let gap: CGFloat = compact ? 4 : 6
        names.frame = CGRect(x: 0, y: top, width: wd - 121, height: 32); layoutNames()
        divider.frame = CGRect(x: wd - 111, y: top + 7, width: 1, height: 18)
        reset.frame = CGRect(x: wd - 100, y: top - 6, width: 100, height: 44)
        let sliderY = top + 32 + gap
        slider.frame = CGRect(x: 0, y: sliderY, width: wd - 40, height: 18)
        value.frame = CGRect(x: wd - 30, y: sliderY, width: 30, height: 18)
        let below = sliderY + 18 + (compact ? 0 : 8)
        if !choices.isHidden {
            choices.frame = slider.isHidden ? CGRect(x: 0, y: sliderY - 4, width: wd, height: 26) : CGRect(x: 0, y: below + (compact ? 2 : 9), width: wd, height: 26)
        }
        if showGuide {
            guideState.isHidden = compact
            guideLine.isHidden = compact
            guideLine.frame = CGRect(x: 0, y: below, width: wd, height: 1)
            let rh: CGFloat = compact ? 30 : 44
            guideRow.frame = CGRect(x: 0, y: below + (compact ? 0 : 1), width: wd, height: rh)
            guideSwitch.frame = CGRect(x: wd - 44, y: (rh - 44) / 2, width: 44, height: 44)
            guideLabel.sizeToFit(); guideState.sizeToFit()
            let colH = guideLabel.bounds.height + (compact ? 0 : 2 + guideState.bounds.height)
            let y0 = (rh - colH) / 2
            guideIcon.frame = CGRect(x: 0, y: y0 + (guideLabel.bounds.height - 12) / 2, width: 12, height: 12)
            guideLabel.frame.origin = CGPoint(x: 20, y: y0)
            guideState.frame = CGRect(x: 20, y: y0 + guideLabel.bounds.height + 2, width: min(guideState.bounds.width, wd - 52 - 20), height: guideState.bounds.height)
        }
    }
}
