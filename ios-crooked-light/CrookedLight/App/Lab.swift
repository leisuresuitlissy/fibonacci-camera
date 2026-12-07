import UIKit
import ImageIO
import UniformTypeIdentifiers

/// Port of Android 1016 MainActivity.labBatch (`-e fibShot batch`), launched with `-clLab 1`: reads
/// Documents/lab/spec.txt (`name|image|MODE|slot=pct,...`), renders each line through the same renderer as a saved
/// photo, writes Documents/lab/out/<name>.jpg (quality 90, as Android) and <name>.png (lossless, for measuring),
/// then Documents/lab/done. Same defaults as Android: Depth 0 except Tilt Shift, slot 5 taken raw, seed 0.37.
enum Lab {
    static var requested: Bool {
        UserDefaults.standard.bool(forKey: "clLab") || ProcessInfo.processInfo.environment["CL_LAB"] != nil
    }

    static func run() {
        let fm = FileManager.default
        let dir = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("lab")
        let spec = dir.appendingPathComponent("spec.txt")
        guard let text = try? String(contentsOf: spec) else { return }
        let out = dir.appendingPathComponent("out")
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)
        DispatchQueue.global(qos: .userInitiated).async {
            var cache: [String: CGImage] = [:]
            for line in text.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty && !line.hasPrefix("#") {
                let f = line.components(separatedBy: "|")
                do {
                    guard f.count >= 3, let mode = ArtMode(rawValue: f[2]) else { throw err("bad line: \(line)") }
                    var v = mode.defaults
                    if mode != .OFF && mode != .TILT_SHIFT { v[mode.depthSlot] = 0 }
                    if f.count > 3, !f[3].isEmpty {
                        for kv in f[3].components(separatedBy: ",") {
                            let p = kv.components(separatedBy: "=")
                            guard p.count == 2, let i = Int(p[0]), let x = Float(p[1]) else { continue }
                            v[i] = i == 5 ? x : x / 100
                        }
                    }
                    let src: CGImage
                    if let c = cache[f[1]] { src = c } else {
                        guard let s = CGImageSourceCreateWithURL(dir.appendingPathComponent(f[1]) as CFURL, nil),
                              let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { throw err("can't read \(f[1])") }
                        src = i; cache[f[1]] = i
                    }
                    let m = Focus.resolve(mode, v, follow: false, nil, subject: nil, tap: nil, aspect: Float(src.width) / Float(src.height))
                    let img = mode == .OFF ? src : try PhotoRenderer.shared.render(src, Recipe(mode: mode, values: v, seed: 0.37, follow: false, mask: m))
                    try write(img, out.appendingPathComponent(f[0] + ".jpg"), UTType.jpeg, quality: 0.9)
                    try write(img, out.appendingPathComponent(f[0] + ".png"), UTType.png, quality: nil)
                } catch {
                    try? "\(error)".write(to: out.appendingPathComponent((f.first ?? "line") + ".err"), atomically: true, encoding: .utf8)
                }
            }
            try? "ok".write(to: dir.appendingPathComponent("done"), atomically: true, encoding: .utf8)
        }
    }

    private static func err(_ s: String) -> NSError { NSError(domain: "lab", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }

    private static func write(_ img: CGImage, _ url: URL, _ type: UTType, quality: CGFloat?) throws {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw err("can't write \(url.lastPathComponent)") }
        var props: [CFString: Any] = [:]
        if let q = quality { props[kCGImageDestinationLossyCompressionQuality] = q }
        CGImageDestinationAddImage(d, img, props as CFDictionary)
        if !CGImageDestinationFinalize(d) { throw err("can't finish \(url.lastPathComponent)") }
    }
}
