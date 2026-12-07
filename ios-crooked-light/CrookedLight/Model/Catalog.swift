import UIKit

/// Android 1016 Catalog.kt: the guide and Look pickers' contents and order, with the same artwork (copied PNGs).
enum Catalog {
    struct GuideItem { let guide: Guide; let name: String; let art: String }
    struct LookItem { let mode: ArtMode; let name: String; let art: String }
    struct Variant { let name: String; let art: String }

    static let guides: [GuideItem] = [
        .init(guide: .OFF, name: "Off", art: "comp_off"), .init(guide: .THIRDS, name: "Thirds", art: "comp_thirds"),
        .init(guide: .PHI_GRID, name: "Grid", art: "comp_grid"), .init(guide: .SPIRAL, name: "Spiral", art: "comp_spiral"),
        .init(guide: .TRIANGLES, name: "Triangle", art: "comp_triangles"), .init(guide: .DIAGONALS, name: "Diagonals", art: "comp_diagonals"),
        .init(guide: .DYNAMIC, name: "Dynamic", art: "comp_dynamic"), .init(guide: .CENTRE, name: "Centre", art: "comp_centre"),
        .init(guide: .MARKS, name: "Crop", art: "comp_crop"),
    ]

    static let looks: [LookItem] = [
        .init(mode: .OFF, name: "Original", art: "look_original"), .init(mode: .HOLGA, name: "Plastic", art: "look_holga"),
        .init(mode: .PINHOLE, name: "Pinhole", art: "look_pinhole"), .init(mode: .TILT_SHIFT, name: "Tilt shift", art: "look_tilt_shift"),
        .init(mode: .GRAINY_FILM, name: "Grainy film", art: "look_grainy_film"), .init(mode: .CROSS_PROCESS, name: "Cross process", art: "look_cross_process"),
        .init(mode: .CYANOTYPE, name: "Cyanotype", art: "look_cyanotype"), .init(mode: .DREAM_LENS, name: "Dream lens", art: "look_dream_lens"),
        .init(mode: .INFRARED, name: "Infrared", art: "look_infrared"), .init(mode: .KINO, name: "Kino", art: "look_kino"),
        .init(mode: .EXPIRED, name: "Expired", art: "look_expired"), .init(mode: .REDSCALE, name: "Redscale", art: "look_redscale"),
        .init(mode: .SOLARISED, name: "Solarised", art: "look_solarised"), .init(mode: .INSTANT, name: "Instant", art: "look_instant"),
        .init(mode: .BLEACH_BYPASS, name: "Bleach bypass", art: "look_bleach_bypass"),
    ]

    static func variants(_ g: Guide) -> [Variant] {
        switch g {
        case .SPIRAL: return [.init(name: "Top left", art: "or_spiral_tl"), .init(name: "Top right", art: "or_spiral_tr"),
                              .init(name: "Bottom left", art: "or_spiral_bl"), .init(name: "Bottom right", art: "or_spiral_br")]
        case .TRIANGLES: return [.init(name: "Diagonal A", art: "or_tri_a"), .init(name: "Diagonal B", art: "or_tri_b")]
        default: return []
        }
    }

    /// Tilt Shift's band only follows guides whose geometry suits a line.
    static let tiltGuides: Set<Guide> = [.THIRDS, .PHI_GRID, .TRIANGLES, .DYNAMIC]

    static func art(_ name: String) -> UIImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png") else { return nil }
        // Android decodes these with inScaled = false (pixels as they are); scale 1 keeps the same sampling
        return UIImage(contentsOfFile: url.path)
    }
}
