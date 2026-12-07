import Foundation

/// Port of Android 1016 Xmp.kt: Crooked Light's fields in each saved JPEG's XMP (own namespace), every other byte kept.
enum Xmp {
    static let NS = "http://ns.lissy.fibcam/crookedlight/1.0/"
    static let PREFIX = "crookedlight"
    static let OFF = "Off"
    static let CAPTURE_LOOK = "CaptureLook"
    static let CAPTURE_COMPOSITION = "CaptureComposition"
    static let CAPTURE_COMPOSITION_VARIANT = "CaptureCompositionVariant"
    static let APPLIED_LOOK = "AppliedLook"
    static let EXPORT_LOOK = "ExportLook"

    struct Capture {
        let look: String; let composition: String; let variant: String?
        func fields() -> [(String, String)] {
            var f = [(CAPTURE_LOOK, look), (CAPTURE_COMPOSITION, composition)]
            if let v = variant { f.append((CAPTURE_COMPOSITION_VARIANT, v)) }
            return f
        }
    }

    static func lookName(_ m: ArtMode) -> String { m == .OFF ? OFF : (Catalog.looks.first { $0.mode == m }?.name ?? m.label) }
    static func guideName(_ g: Guide) -> String { g == .OFF ? OFF : (Catalog.guides.first { $0.guide == g }?.name ?? g.rawValue) }
    static func variantName(_ g: Guide, _ quadrant: Int, _ triFlip: Bool) -> String? {
        switch g {
        case .SPIRAL: let v = Catalog.variants(g); return quadrant < v.count ? v[quadrant].name : nil
        case .TRIANGLES: return Catalog.variants(g)[triFlip ? 1 : 0].name
        default: return nil
        }
    }

    private static let XMP_ID = Array("http://ns.adobe.com/xap/1.0/\u{0}".utf8)
    private static let MAX_PACKET = 65535 - 2 - 29

    private struct Seg { let marker: Int; let start: Int; let end: Int }

    private static func segments(_ j: [UInt8]) -> [Seg]? {
        if j.count < 4 || j[0] != 0xFF || j[1] != 0xD8 { return nil }
        var out: [Seg] = []
        var i = 2
        while i + 4 <= j.count {
            if j[i] != 0xFF { return nil }
            let m = Int(j[i + 1])
            if m == 0xFF { i += 1; continue }
            if m == 0xDA || m == 0xD9 { return out }
            let len = (Int(j[i + 2]) << 8) | Int(j[i + 3])
            if len < 2 || i + 2 + len > j.count { return nil }
            out.append(Seg(marker: m, start: i, end: i + 2 + len))
            i += 2 + len
        }
        return nil
    }

    private static func isXmp(_ j: [UInt8], _ s: Seg) -> Bool {
        if s.marker != 0xE1 || s.end - s.start - 4 < XMP_ID.count { return false }
        return Array(j[(s.start + 4)..<(s.start + 4 + XMP_ID.count)]) == XMP_ID
    }

    private static func packetOf(_ j: [UInt8], _ s: Seg) -> String {
        String(decoding: j[(s.start + 4 + XMP_ID.count)..<s.end], as: UTF8.self)
    }

    static func read(_ jpeg: Data) -> [String: String] {
        let j = [UInt8](jpeg)
        guard let segs = segments(j), let s = segs.first(where: { isXmp(j, $0) }) else { return [:] }
        let packet = packetOf(j, s)
        var out: [String: String] = [:]
        let re = try! NSRegularExpression(pattern: "<\(PREFIX):(\\w+)>([^<]*)</\(PREFIX):\\1>")
        for m in re.matches(in: packet, range: NSRange(packet.startIndex..., in: packet)) {
            out[String(packet[Range(m.range(at: 1), in: packet)!])] = unescape(String(packet[Range(m.range(at: 2), in: packet)!]))
        }
        return out
    }

    /// The JPEG with Crooked Light's fields in its XMP; nil if it can't be tagged safely.
    static func write(_ jpeg: Data, _ fields: [(String, String)]) -> Data? {
        let j = [UInt8](jpeg)
        guard let segs = segments(j) else { return nil }
        let old = segs.first { isXmp(j, $0) }
        let block = description(fields)
        let packet: String
        if let o = old { guard let m = merge(packetOf(j, o), block) else { return nil }; packet = m } else { packet = wrap(block) }
        let body = Array(packet.utf8)
        if body.count > MAX_PACKET { return nil }
        let len = 2 + XMP_ID.count + body.count
        let seg: [UInt8] = [0xFF, 0xE1, UInt8((len >> 8) & 0xFF), UInt8(len & 0xFF)] + XMP_ID + body
        var cutFrom: Int, cutTo: Int
        if let o = old { cutFrom = o.start; cutTo = o.end } else {
            var at = 2
            for s in segs { if s.marker == 0xE0 || s.marker == 0xE1 { at = s.end } else { break } }
            cutFrom = at; cutTo = at
        }
        return Data(Array(j[0..<cutFrom]) + seg + Array(j[cutTo...]))
    }

    private static func description(_ fields: [(String, String)]) -> String {
        var s = "<rdf:Description rdf:about=\"\" xmlns:\(PREFIX)=\"\(NS)\">"
        for (k, v) in fields { s += "<\(PREFIX):\(k)>\(escape(v))</\(PREFIX):\(k)>" }
        return s + "</rdf:Description>"
    }

    private static func wrap(_ block: String) -> String {
        "<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>" +
        "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\">" +
        block + "</rdf:RDF></x:xmpmeta><?xpacket end=\"w\"?>"
    }

    private static func merge(_ packet: String, _ block: String) -> String? {
        var cleaned = packet.replacingOccurrences(of: "<\(PREFIX):(\\w+)>[^<]*</\(PREFIX):\\1>", with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: "\\s\(PREFIX):\\w+=\"[^\"]*\"", with: "", options: .regularExpression)
        let ns = NSRegularExpression.escapedPattern(for: NS)
        cleaned = cleaned.replacingOccurrences(of: "<rdf:Description rdf:about=\"\" xmlns:\(PREFIX)=\"\(ns)\"\\s*(/>|>\\s*</rdf:Description>)", with: "", options: .regularExpression)
        guard let r = cleaned.range(of: "</rdf:RDF>", options: .backwards) else { return nil }
        return String(cleaned[..<r.lowerBound]) + block + String(cleaned[r.lowerBound...])
    }

    private static func escape(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    private static func unescape(_ s: String) -> String { s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&amp;", with: "&") }
}
