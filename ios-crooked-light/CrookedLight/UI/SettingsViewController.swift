import UIKit

/// Port of Android 1016 MainActivity.openSettings / confirmReset / showAbout / openPrivacyPolicy.
/// A full-screen Carbon page over the camera: header (back + "Settings"), Photos, Camera, Composition guides cards,
/// then Reset camera settings, About Crooked Light and Privacy policy action cards.
final class SettingsViewController: UIViewController {
    static let privacyURL = "https://leisuresuitlissy.com.au/crooked-light/privacy/"

    var onChange: ((Bool, Bool, CGFloat, Bool) -> Void)?
    var onClose: (() -> Void)?
    var onReset: (() -> Void)?

    private var saveOriginal: Bool
    private var remember: Bool
    private var guideOpacity: CGFloat
    private let head = UIView()
    private let scroll = UIScrollView()
    private let body = UIStackView()
    private let pct = makeLabel("", T.medium(12), T.amber)

    init(saveOriginal: Bool, remember: Bool, guideOpacity: CGFloat) {
        self.saveOriginal = saveOriginal; self.remember = remember; self.guideOpacity = guideOpacity
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func changed() { onChange?(saveOriginal, remember, guideOpacity, Haptics.enabled) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = T.carbon
        // header: 44x48 back icon, 2pt gap, "Settings" 22 semibold
        let back = UIButton(type: .custom)
        back.setImage(VectorIcon.image("ic_back", size: 24), for: .normal)
        back.accessibilityLabel = "Back to camera"
        back.addTarget(self, action: #selector(close), for: .touchUpInside)
        back.frame = CGRect(x: 6, y: 0, width: 44, height: 48)
        head.addSubview(back)
        let title = makeLabel("Settings", T.semibold(22), T.ivory)
        title.sizeToFit(); title.frame.origin = CGPoint(x: 52, y: (48 - title.bounds.height) / 2)
        head.addSubview(title)
        view.addSubview(head)

        scroll.showsVerticalScrollIndicator = false; scroll.alwaysBounceVertical = false
        view.addSubview(scroll)
        body.axis = .vertical; body.alignment = .fill; body.spacing = 0
        body.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            body.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            body.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            body.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            body.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])

        let photos = section("Photos", first: true)
        photos.addArrangedSubview(switchRow("Save original copy", "Keep an unfiltered copy when a Look is applied.", saveOriginal) { [weak self] v in self?.saveOriginal = v; self?.changed() })
        let cam = section("Camera")
        cam.addArrangedSubview(switchRow("Remember my settings", "Restore the last Look, guide and exposure value.", remember) { [weak self] v in self?.remember = v; self?.changed() })
        let hair = UIView(); hair.backgroundColor = T.carbon.withAlphaComponent(0.7)
        let hairWrap = UIView(); hairWrap.addSubview(hair)
        hair.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([hair.leadingAnchor.constraint(equalTo: hairWrap.leadingAnchor), hair.topAnchor.constraint(equalTo: hairWrap.topAnchor),
                                     hair.heightAnchor.constraint(equalToConstant: 1), hair.widthAnchor.constraint(equalToConstant: 320),
                                     hairWrap.heightAnchor.constraint(equalToConstant: 1)])
        hairWrap.clipsToBounds = true
        cam.addArrangedSubview(hairWrap)
        cam.addArrangedSubview(switchRow("Haptic feedback", "Use subtle vibrations when adjusting controls.", Haptics.enabled) { [weak self] v in
            Haptics.enabled = v; self?.changed(); if v { Haptics.confirm() }
        })

        let g = section("Composition guides")
        let gBox = UIStackView(); gBox.axis = .vertical; gBox.spacing = 0
        gBox.isLayoutMarginsRelativeArrangement = true; gBox.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        let gHead = UIView()
        let gTitle = makeLabel("Guide opacity", T.medium(14), T.ivory)
        pct.text = "\(Int((guideOpacity * 100).rounded()))%"
        for v in [gTitle, pct] { v.translatesAutoresizingMaskIntoConstraints = false; gHead.addSubview(v) }
        NSLayoutConstraint.activate([gHead.heightAnchor.constraint(equalToConstant: 20),
                                     gTitle.leadingAnchor.constraint(equalTo: gHead.leadingAnchor), gTitle.centerYAnchor.constraint(equalTo: gHead.centerYAnchor),
                                     pct.trailingAnchor.constraint(equalTo: gHead.trailingAnchor), pct.centerYAnchor.constraint(equalTo: gHead.centerYAnchor)])
        gBox.addArrangedSubview(gHead)
        gBox.setCustomSpacing(12, after: gHead)
        let gDesc = lined("Keep guides visible without obscuring your photo.", T.regular(12), T.subtle, 16.8)
        gDesc.numberOfLines = 2
        gBox.addArrangedSubview(gDesc)
        gBox.setCustomSpacing(12, after: gDesc)
        let slider = ValueSlider(ticks: false, handleColor: T.ivory)
        slider.value = Float(guideOpacity); slider.accessibilityLabel = "Guide opacity"
        slider.onChange = { [weak self] v in
            guard let me = self else { return }
            me.guideOpacity = CGFloat(v); me.pct.text = "\(Int((CGFloat(v) * 100).rounded()))%"; me.changed()
        }
        slider.heightAnchor.constraint(equalToConstant: 22).isActive = true
        gBox.addArrangedSubview(slider)
        g.addArrangedSubview(gBox)

        addAction("Reset camera settings", icon: "ic_reset_cam", top: 24) { [weak self] in self?.confirmReset() }
        addAction("About Crooked Light", icon: "ic_chevron", top: 10) { [weak self] in self?.showAbout() }
        addAction("Privacy policy", icon: "ic_chevron", top: 10) { [weak self] in self?.openPrivacy() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let top = view.safeAreaInsets.top, bottom = view.safeAreaInsets.bottom
        head.frame = CGRect(x: 0, y: top + 8, width: view.bounds.width, height: 48)
        scroll.frame = CGRect(x: 0, y: head.frame.maxY, width: view.bounds.width, height: view.bounds.height - head.frame.maxY)
        scroll.contentInset.bottom = bottom
    }

    // ---- pieces (section / card / switchRow / actionCard)
    private func lined(_ s: String, _ f: UIFont, _ c: UIColor, _ lh: CGFloat) -> UILabel {
        let l = UILabel(); l.numberOfLines = 0
        let p = NSMutableParagraphStyle(); p.minimumLineHeight = lh; p.maximumLineHeight = lh
        l.attributedText = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c, .paragraphStyle: p])
        return l
    }

    private func section(_ title: String, first: Bool = false) -> UIStackView {
        if !first, let last = body.arrangedSubviews.last { body.setCustomSpacing(24, after: last) }
        let t = makeLabel(title, T.medium(11), T.amber, caps: true)
        body.addArrangedSubview(t)
        body.setCustomSpacing(10, after: t)
        let card = UIStackView(); card.axis = .vertical
        card.backgroundColor = T.graphite; card.layer.cornerRadius = 12; card.clipsToBounds = true
        body.addArrangedSubview(card)
        return card
    }

    private func switchRow(_ title: String, _ desc: String, _ on: Bool, _ toggled: @escaping (Bool) -> Void) -> UIView {
        let row = UIView()
        let col = UIStackView(); col.axis = .vertical; col.spacing = 4
        col.addArrangedSubview(lined(title, T.medium(14), T.ivory, 19.6))
        let d = lined(desc, T.regular(12), T.subtle, 16.8); d.numberOfLines = 3
        col.addArrangedSubview(d)
        let sw = SwitchView(); sw.checked = on; sw.accessibilityLabel = title; sw.onToggle = toggled
        for v in [col, sw] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; row.addSubview(v) }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 82),
            col.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            col.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: 14),
            col.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            col.trailingAnchor.constraint(equalTo: sw.leadingAnchor, constant: -12),
            sw.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            sw.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            sw.widthAnchor.constraint(equalToConstant: 44), sw.heightAnchor.constraint(equalToConstant: 44),
        ])
        return row
    }

    private var actions: [UIControl: () -> Void] = [:]
    private func addAction(_ title: String, icon: String, top: CGFloat, _ go: @escaping () -> Void) {
        if let last = body.arrangedSubviews.last { body.setCustomSpacing(top, after: last) }
        let c = UIControl(); c.backgroundColor = T.graphite; c.layer.cornerRadius = 12
        c.accessibilityLabel = title; c.isAccessibilityElement = true; c.accessibilityTraits = .button
        let l = makeLabel(title, T.medium(13), T.ivory)
        let i = UIImageView(image: VectorIcon.image(icon, size: 18))
        for v in [l, i] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; v.isUserInteractionEnabled = false; c.addSubview(v) }
        NSLayoutConstraint.activate([
            c.heightAnchor.constraint(equalToConstant: 48),
            l.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 16), l.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            i.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -16), i.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            i.widthAnchor.constraint(equalToConstant: 18), i.heightAnchor.constraint(equalToConstant: 18),
        ])
        c.addTarget(self, action: #selector(actionTap(_:)), for: .touchUpInside)
        actions[c] = go
        body.addArrangedSubview(c)
    }
    @objc private func actionTap(_ c: UIControl) { actions[c]?() }

    @objc private func close() { onClose?() }

    /// Clears camera preferences (guide, Looks, exposure, toggles). Photos and their saved Look recipes are untouched.
    private func confirmReset() {
        Sheet.confirm(in: view, title: "Reset camera settings?",
                      message: "Guides, Looks, exposure and these preferences go back to their defaults. Your photos aren't affected.",
                      action: "Reset") { [weak self] in self?.onReset?() }
    }

    private func showAbout() {
        let info = Bundle.main.infoDictionary
        let name = info?["CFBundleShortVersionString"] as? String ?? "?"
        let code = info?["CFBundleVersion"] as? String ?? "?"
        Sheet.show(in: view) { box, dismiss in
            let t = makeLabel("Crooked Light", T.semibold(17), T.ivory)
            box.addArrangedSubview(t); box.setCustomSpacing(6, after: t)
            let v = makeLabel("Version \(name) (build \(code))", T.regular(13), T.subtle)
            box.addArrangedSubview(v); box.setCustomSpacing(14, after: v)
            // Android says "Updates come through Google Play."; the iPhone equivalent is the App Store.
            let u = makeLabel("Updates come through the App Store.", T.regular(12), T.subtle)
            box.addArrangedSubview(u); box.setCustomSpacing(20, after: u)
            box.addArrangedSubview(Sheet.button("Done", primary: true) { dismiss() })
        }
    }

    private func openPrivacy() {
        if let u = URL(string: Self.privacyURL) { UIApplication.shared.open(u) }
    }
}
