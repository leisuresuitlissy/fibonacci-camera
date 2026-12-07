import UIKit

/// Crooked Light design tokens, as Android 1016's T (Ui.kt). One Android dp = one iOS point.
enum T {
    static let amber = UIColor(rgb: 0xE9B65B)
    static let carbon = UIColor(rgb: 0x101112)
    static let graphite = UIColor(rgb: 0x232528)
    static let ivory = UIColor(rgb: 0xF4EDE1)
    static let border = UIColor(rgb: 0x4F5256)
    /// Secondary text in Settings.
    static let subtle = UIColor(rgb: 0xAAA69E)
    /// The slider handle in the Look controls.
    static let handle = UIColor(rgb: 0xF2ECE0)
    /// Selected labels and markers in the composition thumbnails.
    static let marker = UIColor(rgb: 0xE9B957)

    static func regular(_ s: CGFloat) -> UIFont { UIFont(name: "Inter-Regular", size: s) ?? .systemFont(ofSize: s) }
    static func medium(_ s: CGFloat) -> UIFont { UIFont(name: "Inter-Medium", size: s) ?? .systemFont(ofSize: s, weight: .medium) }
    static func semibold(_ s: CGFloat) -> UIFont { UIFont(name: "Inter-SemiBold", size: s) ?? .systemFont(ofSize: s, weight: .semibold) }
}

extension UIColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }
}

/// Android's TextView with letterSpacing (em) and optional caps, for labels in the design's sizes.
func makeLabel(_ s: String, _ font: UIFont, _ color: UIColor, spacing: CGFloat = 0, caps: Bool = false) -> UILabel {
    let l = UILabel()
    l.font = font; l.textColor = color; l.numberOfLines = 1
    l.setText(caps ? s.uppercased() : s, spacing: spacing)
    return l
}

extension UILabel {
    func setText(_ s: String, spacing: CGFloat = 0) {
        if spacing == 0 { text = s; return }
        attributedText = NSAttributedString(string: s, attributes: [.kern: spacing * font.pointSize, .font: font as Any, .foregroundColor: textColor as Any])
    }
}
