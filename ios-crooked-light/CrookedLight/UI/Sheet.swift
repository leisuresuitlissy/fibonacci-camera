import UIKit

/// Android 1016 MainActivity.sheet / sheetButton: a dark Graphite box, 16 radius, 90% of the screen wide,
/// 20/20/20/16 padding, centred over a dim. Tapping outside dismisses it like a Dialog.
enum Sheet {
    private final class Dim: UIView {
        weak var box: UIView?
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let t = touches.first, let b = box, !b.frame.contains(t.location(in: self)) { removeFromSuperview() }
        }
    }
    private final class Button: UIButton {
        var go: (() -> Void)?
        @objc func fire() { go?() }
    }

    static func show(in host: UIView, _ build: (UIStackView, @escaping () -> Void) -> Void) {
        let dim = Dim(frame: host.bounds)
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let box = UIStackView(); box.axis = .vertical
        box.backgroundColor = T.graphite; box.layer.cornerRadius = 16
        box.isLayoutMarginsRelativeArrangement = true; box.layoutMargins = UIEdgeInsets(top: 20, left: 20, bottom: 16, right: 20)
        box.translatesAutoresizingMaskIntoConstraints = false
        dim.addSubview(box); dim.box = box
        NSLayoutConstraint.activate([box.centerXAnchor.constraint(equalTo: dim.centerXAnchor), box.centerYAnchor.constraint(equalTo: dim.centerYAnchor),
                                     box.widthAnchor.constraint(equalTo: dim.widthAnchor, multiplier: 0.9)])
        build(box) { [weak dim] in dim?.removeFromSuperview() }
        host.addSubview(dim)
    }

    /// Title (17 semibold Ivory), message (13 Subtle, 8 above / 16 below), then Cancel + primary buttons side by side.
    static func confirm(in host: UIView, title: String, message: String, action: String, _ go: @escaping () -> Void) {
        show(in: host) { box, dismiss in
            let t = makeLabel(title, T.semibold(17), T.ivory)
            box.addArrangedSubview(t); box.setCustomSpacing(8, after: t)
            let m = text(message, T.regular(13), T.subtle)
            box.addArrangedSubview(m); box.setCustomSpacing(16, after: m)
            let row = UIStackView(); row.axis = .horizontal; row.spacing = 10; row.distribution = .fillEqually
            row.addArrangedSubview(button("Cancel", primary: false) { dismiss() })
            row.addArrangedSubview(button(action, primary: true) { dismiss(); go() })
            box.addArrangedSubview(row)
        }
    }

    static func text(_ s: String, _ f: UIFont, _ c: UIColor) -> UILabel {
        let l = UILabel(); l.numberOfLines = 0; l.font = f; l.textColor = c; l.text = s; return l
    }

    static func button(_ t: String, primary: Bool, _ go: @escaping () -> Void) -> UIButton {
        let b = Button(type: .custom)
        b.setAttributedTitle(NSAttributedString(string: t, attributes: [.font: T.medium(14), .foregroundColor: primary ? T.carbon : T.ivory]), for: .normal)
        b.backgroundColor = primary ? T.amber : T.carbon; b.layer.cornerRadius = 12
        if !primary { b.layer.borderWidth = 1; b.layer.borderColor = T.border.cgColor }
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        b.go = go; b.addTarget(b, action: #selector(Button.fire), for: .touchUpInside)
        return b
    }
}
