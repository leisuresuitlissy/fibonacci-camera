import UIKit

/// Port of Android 1016 MainActivity.showViewer + PhotoPager: the shot full screen on black, Back at top left,
/// a Carbon toolbar with Share / Edit / Delete that always acts on the photo on screen. Page 0 is the newest
/// shot; swiping right to left goes to older ones, no wrapping, 24pt gap between pages.
final class ViewerViewController: UIViewController, UIScrollViewDelegate {
    var onClose: (() -> Void)?
    var onEdit: ((PhotoStore.Shot) -> Void)?
    private var shots: [PhotoStore.Shot]
    private var index: Int
    private let pager = UIScrollView()
    private var views: [Int: UIImageView] = [:]
    private let back = UIButton(type: .custom)
    private let bar = UIView()
    private let gap: CGFloat = 24
    private let toast = UILabel()

    init(shots: [PhotoStore.Shot], at: Int) {
        self.shots = shots; index = min(max(at, 0), max(shots.count - 1, 0))
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        pager.isPagingEnabled = true; pager.showsHorizontalScrollIndicator = false; pager.delegate = self
        pager.clipsToBounds = false; pager.contentInsetAdjustmentBehavior = .never
        view.addSubview(pager)
        back.setImage(VectorIcon.image("ic_back", size: 24), for: .normal)
        back.accessibilityLabel = "Back to camera"
        back.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(back)
        bar.backgroundColor = T.carbon
        view.addSubview(bar)
        for (i, (icon, name)) in [("ic_share", "Share"), ("ic_edit", "Edit"), ("ic_delete", "Delete")].enumerated() {
            let c = UIControl(); c.tag = i; c.accessibilityLabel = name; c.isAccessibilityElement = true; c.accessibilityTraits = .button
            let iv = UIImageView(image: VectorIcon.image(icon, size: 24)); iv.isUserInteractionEnabled = false; iv.tag = 100
            let l = makeLabel(name, T.medium(12), T.ivory); l.isUserInteractionEnabled = false; l.tag = 101
            c.addSubview(iv); c.addSubview(l)
            c.addTarget(self, action: #selector(act(_:)), for: .touchUpInside)
            bar.addSubview(c)
        }
        toast.font = T.medium(13); toast.textColor = T.ivory; toast.backgroundColor = T.graphite
        toast.textAlignment = .center; toast.layer.cornerRadius = 12; toast.clipsToBounds = true; toast.alpha = 0
        view.addSubview(toast)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let top = view.safeAreaInsets.top, bottom = view.safeAreaInsets.bottom, w = view.bounds.width
        back.frame = CGRect(x: 6, y: top + 4, width: 48, height: 48)
        bar.frame = CGRect(x: 0, y: view.bounds.height - bottom - 88, width: w, height: bottom + 88)
        let cw = w / 3
        for c in bar.subviews {
            c.frame = CGRect(x: CGFloat(c.tag) * cw, y: 0, width: cw, height: 88)
            guard let iv = c.viewWithTag(100), let l = c.viewWithTag(101) as? UILabel else { continue }
            l.sizeToFit()
            let total = 24 + 6 + l.bounds.height
            iv.frame = CGRect(x: (cw - 24) / 2, y: (88 - total) / 2, width: 24, height: 24)
            l.frame.origin = CGPoint(x: (cw - l.bounds.width) / 2, y: iv.frame.maxY + 6)
        }
        // pages: the photo area sits between the 56pt header and the toolbar; each page is one screen + gap wide
        let ph = bar.frame.minY - (top + 56)
        pager.frame = CGRect(x: 0, y: top + 56, width: w + gap, height: ph)
        pager.contentSize = CGSize(width: CGFloat(shots.count) * (w + gap), height: ph)
        for (i, v) in views { v.frame = pageFrame(i) }
        pager.contentOffset = CGPoint(x: CGFloat(index) * (w + gap), y: 0)
        fill()
    }

    private func pageFrame(_ i: Int) -> CGRect {
        CGRect(x: CGFloat(i) * (view.bounds.width + gap), y: 0, width: view.bounds.width, height: pager.bounds.height)
    }

    /// Keeps the page before, this one and the page after, like PhotoPager's three image views.
    private func fill() {
        let keep = Set([index - 1, index, index + 1].filter { $0 >= 0 && $0 < shots.count })
        for (i, v) in views where !keep.contains(i) { v.removeFromSuperview(); views[i] = nil }
        let target = view.bounds.width * UIScreen.main.scale
        for i in keep where views[i] == nil {
            let v = UIImageView(frame: pageFrame(i)); v.contentMode = .scaleAspectFit; v.accessibilityLabel = "Photo"
            pager.addSubview(v); views[i] = v
            guard let id = shots[i].shown else { continue }
            PhotoStore.shared.image(id, size: CGSize(width: target, height: target * 2), done: { [weak self, weak v] img in
                DispatchQueue.main.async {
                    guard let me = self, let v = v else { return }
                    if let img = img { v.image = img }
                    else if i == me.index { me.gone() }
                }
            })
        }
    }

    func scrollViewDidScroll(_ s: UIScrollView) {
        let w = view.bounds.width + gap
        let i = Int((s.contentOffset.x / w).rounded())
        if i != index && i >= 0 && i < shots.count { index = i; fill() }
    }

    private var onScreen: PhotoStore.Shot? { shots.indices.contains(index) ? shots[index] : nil }

    @objc private func act(_ c: UIControl) {
        guard let s = onScreen else { return }
        switch c.tag {
        case 0: share(s)
        case 1: if let e = onEdit { e(s) } else { say("Edit arrives in the next pass") }
        default: confirmDelete(s)
        }
    }

    /// Shares the saved JPEG bytes as they are (Look/composition XMP included), under the shot's own name.
    private func share(_ s: PhotoStore.Shot) {
        guard let id = s.shown else { return }
        PhotoStore.shared.data(id) { [weak self] d in
            DispatchQueue.main.async {
                guard let me = self, let d = d else { return }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(s.name + ".jpg")
                try? d.write(to: url)
                let a = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                a.popoverPresentationController?.sourceView = me.bar
                me.present(a, animated: true)
            }
        }
    }

    private func confirmDelete(_ s: PhotoStore.Shot) {
        let both = s.deleteTargets.count > 1
        Sheet.confirm(in: view, title: "Delete this photo?",
                      message: both ? "It's removed from your gallery, along with its unfiltered original." : "It's removed from your gallery.",
                      action: "Delete") { [weak self] in self?.delete(s) }
    }

    /// iOS always asks again before an app deletes from the photo library; cancelling there keeps the photo.
    private func delete(_ s: PhotoStore.Shot) {
        PhotoStore.shared.delete(s.deleteTargets) { [weak self] ok in
            guard let me = self, ok else { return }
            PhotoStore.shared.remove(s)
            me.say("Photo deleted")
            me.reload(at: me.index)
        }
    }

    /// After a delete: the next older shot, or the next newer one if that was the oldest; back to the camera when none are left.
    private func reload(at i: Int) {
        shots = PhotoStore.shared.live()
        if shots.isEmpty { close(); return }
        index = min(i, shots.count - 1)
        for v in views.values { v.removeFromSuperview() }
        views = [:]
        view.setNeedsLayout()
    }

    /// The photo was deleted elsewhere (in Photos): back to the camera, as on Android.
    private func gone() {
        close()
    }

    private func say(_ s: String) {
        toast.text = s
        let w = (s as NSString).size(withAttributes: [.font: toast.font!]).width + 32
        toast.frame = CGRect(x: (view.bounds.width - w) / 2, y: bar.frame.minY - 52, width: w, height: 36)
        toast.layer.removeAllAnimations()
        UIView.animate(withDuration: 0.15) { self.toast.alpha = 1 }
        UIView.animate(withDuration: 0.25, delay: 1.6, options: [], animations: { self.toast.alpha = 0 })
    }

    @objc private func close() {
        let cb = onClose
        dismiss(animated: false) { cb?() }
    }
}
