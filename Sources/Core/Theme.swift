import AppKit

/// Colors, fonts and small helpers shared by every widget.
enum Theme {
    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }

    /// Parses "#RRGGBB" or "#RRGGBBAA".
    static func hex(_ s: String) -> NSColor? {
        var h = s.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard let v = UInt64(h, radix: 16) else { return nil }
        if h.count == 8 { return rgb(UInt32(v >> 8), CGFloat(v & 0xFF) / 255) }
        return h.count == 6 ? rgb(UInt32(v)) : nil
    }

    /// Accent used for highlights (configurable via "accent" in config.json).
    static var accent      = rgb(0x4C9BFF)

    // Antigravity cosmic palette (Agy's own colors — fixed)
    static let cosmicBlue  = rgb(0x4C9BFF)
    static let cosmicLight = rgb(0x8EC5FF)
    static let cosmicDeep  = rgb(0x2B6CB0)
    static let nebula      = rgb(0x7B61FF)
    static let cyan        = rgb(0x38BDF8)
    static let ink         = rgb(0x0E1525)
    static let starlight   = rgb(0xEEF4FF)

    // UI
    static let text        = NSColor(white: 1, alpha: 0.92)
    static let dim         = NSColor(white: 1, alpha: 0.52)
    static let faint       = NSColor(white: 1, alpha: 0.26)
    static let panel       = NSColor(white: 1, alpha: 0.115)
    static let panelHi     = NSColor(white: 1, alpha: 0.24)

    // Status
    static let green  = rgb(0x3CCB8B)
    static let amber  = rgb(0xF5C451)
    static let red    = rgb(0xF06A5F)
    static let blue   = rgb(0x8EC5FF)
    static let blush  = rgb(0xF59AA0, 0.6)
    static let heart  = rgb(0xFF5C7A)

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .semibold, color: NSColor) -> NSImage? {
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return img.withSymbolConfiguration(cfg)
    }

    /// Color that moves green -> amber -> red as `level` goes 0 -> 1.
    static func load(_ level: Double) -> NSColor {
        if level < 0.6 { return green }
        if level < 0.85 { return amber }
        return red
    }
}

/// Draw a single truncated line of text inside `rect` (flipped coordinates).
func drawText(_ s: String, font: NSFont, color: NSColor, in rect: NSRect, align: NSTextAlignment = .left) {
    let p = NSMutableParagraphStyle()
    p.lineBreakMode = .byTruncatingTail
    p.alignment = align
    (s as NSString).draw(with: rect,
                         options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                         attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
}

func textWidth(_ s: String, font: NSFont) -> CGFloat {
    (s as NSString).size(withAttributes: [.font: font]).width
}

enum Fmt {
    static func tokens(_ n: Int64) -> String {
        let d = Double(n)
        switch d {
        case ..<1_000: return "\(n)"
        case ..<10_000: return String(format: "%.1fK", d / 1_000)
        case ..<1_000_000: return String(format: "%.0fK", d / 1_000)
        case ..<10_000_000: return String(format: "%.2fM", d / 1_000_000)
        case ..<1_000_000_000: return String(format: "%.1fM", d / 1_000_000)
        default: return String(format: "%.2fB", d / 1_000_000_000)
        }
    }

    /// 0:42, 3:07, 1:05:09
    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 42s, 2m 10s, 1h 05m
    static func duration(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h \(String(format: "%02d", (s / 60) % 60))m"
    }

    /// 2h14m, 14m, 3d4h
    static func countdown(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s >= 86_400 { return "\(s / 86_400)d\((s / 3600) % 24)h" }
        if s >= 3600 { return "\(s / 3600)h\(String(format: "%02d", (s / 60) % 60))m" }
        return "\(max(1, s / 60))m"
    }

    static func bytes(_ b: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useGB, .useTB, .useMB]
        return f.string(fromByteCount: b)
    }

    static func ago(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60)m ago" }
        if s < 86_400 { return "\(s / 3600)h ago" }
        return "\(s / 86_400)d ago"
    }
}
