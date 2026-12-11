import AppKit

/// Agy — the 8-bit cosmic Antigravity mascot:
/// a zero-gravity pixel astronaut/bot with a glowing cyan visor, antenna orb, and hover boots.
///
/// Grid: 16 x 10 square pixels.
/// Antenna at cols 7-8 (row 0), helmet/body cols 2-13 (rows 1-7),
/// dark visor cols 3-12 (rows 2-4) with glowing eyes at cols 5 & 10,
/// arms cols 0-1 & 14-15 (rows 4-5), hover boots at cols 3-4 & 11-12 (rows 8-9).
final class Agy {
    enum Mood: Equatable {
        case idle, working, happy, attention, sleepy, love, worried, dance,
             cool, wave, dizzy, party, jam, coffee, charged
    }

    var mood: Mood = .idle { didSet { if mood != oldValue { moodStart = Clock.t() } } }
    var bodyColor = Theme.cosmicBlue
    var hardHat = false
    var hammer = 0            // 0 none · 1 raised · 2 striking
    var lookOverride: Int?
    private(set) var moodStart = Clock.t()

    private var nextBlink = 0.0, blinkStart = -10.0
    private var lookX = 0, nextLook = 0.0
    private var wiggleUntil = 0.0, nextWiggle = 3.0
    private let visor = Theme.ink
    private let eyeColor = Theme.starlight

    static let cols = 16, rows = 10

    // MARK: Draw

    /// Draws Agy with pixel size `p`, top-left at `origin` (flipped coordinates).
    func draw(ctx: CGContext, origin: CGPoint, p: CGFloat, t: Double = Clock.t()) {
        let mt = t - moodStart
        tickIdle(t)
        ctx.setShouldAntialias(false)
        defer { ctx.setShouldAntialias(true) }

        var dx = 0, dy = 0
        var armL = 0, armR = 0
        var legs = [2, 2]          // left boot, right boot heights
        var body = bodyColor
        var topRow = 1

        switch mood {
        case .idle:
            if t < wiggleUntil { armR = 1 }
            // subtle zero-g hover bob
            if Int(t * 2) % 2 == 1 { legs = [1, 1] }
        case .working:
            let step = Int(t * 6) % 2
            legs = step == 0 ? [2, 1] : [1, 2]
        case .happy:
            if mt < 2.2 { dy = -Int((abs(sin(mt * .pi * 1.6)) * 2.4).rounded()) }
            armL = 1; armR = 1
            if dy < 0 { legs = [1, 1] }
        case .attention:
            let w = Int(t * 5) % 2
            armL = w; armR = 1 - w
            if Int(t * 3) % 2 == 0 { body = Theme.cosmicLight }
        case .sleepy:
            if (t.truncatingRemainder(dividingBy: 2.6)) < 1.3 { topRow = 2 }
        case .love:
            if mt < 1.5 { dy = -Int((abs(sin(mt * .pi * 2)) * 1.4).rounded()) }
        case .worried:
            dx = Int(t * 10) % 2 == 0 ? 0 : 1
            if Int(t * 10) % 4 == 0 { dx = 0 }
        case .dance:
            let b = Int(t * 4) % 2
            armL = b; armR = 1 - b
            dx = b == 0 ? -1 : 1
            dy = Int(t * 8) % 2 == 0 ? -1 : 0
        case .cool:
            if Int(mt * 2.5) % 2 == 1, mt < 2 { dy = 1 }
            armR = mt > 0.4 && mt < 1.2 ? 1 : 0
        case .wave:
            armR = Int(t * 7) % 2
        case .dizzy:
            dx = [0, 1, 0, -1][Int(t * 6) % 4]
        case .party:
            armL = 1; armR = 1
            dy = Int(t * 5) % 2 == 0 ? -1 : 0
            legs = dy < 0 ? [1, 1] : legs
        case .jam:
            dy = Int(t * 4.3) % 2 == 0 ? 0 : 1
            armL = Int(t * 4.3) % 2
        case .coffee:
            armR = 1
        case .charged:
            body = Int(t * 8) % 2 == 0 ? Theme.cyan : bodyColor
            armL = 1; armR = 1
        }

        if hammer == 1 { armR = 1 }
        let o = CGPoint(x: origin.x + CGFloat(dx) * p, y: origin.y + CGFloat(dy) * p)
        func px(_ c: Int, _ r: Int, _ w: Int = 1, _ h: Int = 1, _ color: NSColor) {
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: o.x + CGFloat(c) * p, y: o.y + CGFloat(r) * p, width: CGFloat(w) * p, height: CGFloat(h) * p))
        }

        // Antenna orb (row 0) when no hard hat
        if !hardHat {
            let orbColor = (mood == .working || mood == .charged) && Int(t * 6) % 2 == 0 ? Theme.cyan : Theme.cosmicLight
            px(7, 0, 2, 1, orbColor)
        }

        // Helmet + suit body
        px(2, topRow, 12, 8 - topRow, body)
        // Visor recess
        px(3, max(topRow + 1, 2), 10, 3, visor)
        // Arms
        px(0, armL == 1 ? 2 : 4, 2, 2, body)
        px(14, armR == 1 ? 2 : 4, 2, 2, body)
        // Hover boots
        px(3, 8, 2, legs[0], Theme.cosmicDeep)
        px(11, 8, 2, legs[1], Theme.cosmicDeep)

        // Construction gear
        if hardHat { Agy.drawHat(ctx, origin: o, p: p) }
        if hammer == 1 {
            px(16, -1, 1, 4, Theme.rgb(0x8B5A2B)); px(15, -3, 3, 2, Theme.rgb(0x9AA0A6)); px(15, -3, 3, 1, Theme.rgb(0xC9CED3))
        } else if hammer == 2 {
            px(16, 5, 3, 1, Theme.rgb(0x8B5A2B)); px(19, 3, 2, 4, Theme.rgb(0x9AA0A6)); px(19, 3, 1, 4, Theme.rgb(0xC9CED3))
        }

        // Visor eyes
        let look = lookOverride ?? lookX
        let el = 5 + look, er = 10 + look
        let blinking = t - blinkStart < 0.13
        switch mood {
        case .happy, .dance, .party, .jam, .wave:
            for e in [el, er] { px(e - 1, 3, 1, 1, Theme.cyan); px(e, 2, 1, 1, Theme.cyan); px(e + 1, 3, 1, 1, Theme.cyan) }
        case .cool:
            px(3, 2, 4, 2, Theme.cyan); px(9, 2, 4, 2, Theme.cyan)
            px(4, 2, 1, 1, Theme.starlight); px(10, 2, 1, 1, Theme.starlight)
        case .dizzy:
            let k = Int(t * 6) % 4
            let off = [(0, 0), (1, 0), (1, 1), (0, 1)][k], off2 = [(1, 1), (0, 1), (0, 0), (1, 0)][k]
            px(5 + off.0, 2 + off.1, 1, 1, Theme.cyan); px(10 + off2.0, 2 + off2.1, 1, 1, Theme.cyan)
        case .coffee, .sleepy:
            px(4, 3, 2, 1, eyeColor); px(10, 3, 2, 1, eyeColor)
        case .charged:
            px(5, 2, 2, 2, Theme.amber); px(9, 2, 2, 2, Theme.amber)
        case .love:
            for e in [5, 10] {
                px(e - 1, 2, 1, 1, Theme.heart); px(e + 1, 2, 1, 1, Theme.heart)
                px(e - 1, 3, 3, 1, Theme.heart); px(e, 4, 1, 1, Theme.heart)
            }
        case .attention:
            px(5, 2, 2, 2, Theme.amber); px(9, 2, 2, 2, Theme.amber)
        case .working:
            let r = blinking ? 3 : 2
            px(6, r, 1, blinking ? 1 : 2, Theme.cyan); px(11, r, 1, blinking ? 1 : 2, Theme.cyan)
        default:
            if blinking { px(el, 3, 1, 1, eyeColor); px(er, 3, 1, 1, eyeColor) }
            else { px(el, 2, 1, 2, Theme.cyan); px(er, 2, 1, 2, Theme.cyan) }
        }

        // Extras
        let base = origin
        func epx(_ c: CGFloat, _ r: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor, scale: CGFloat = 1) {
            ctx.setFillColor(color.cgColor)
            let q = p * scale
            ctx.fill(CGRect(x: base.x + c * q, y: base.y + r * q, width: w * q, height: h * q))
        }
        switch mood {
        case .happy:
            for i in 0..<3 {
                let ph = (mt * 1.6 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1)
                guard ph < 0.6 else { continue }
                let spots: [(CGFloat, CGFloat)] = [(17, 1.5), (14.8, -0.6), (-0.6, 1.2)]
                let (c, r) = spots[i]
                let col = i == 1 ? Theme.starlight : Theme.cyan
                epx(c, r - 1, 1, 3, col); epx(c - 1, r, 3, 1, col)
            }
        case .attention:
            epx(17, 0, 1, 3, Theme.red); epx(17, 4, 1, 1, Theme.red)
        case .sleepy:
            let ph = CGFloat((t * 0.5).truncatingRemainder(dividingBy: 1))
            let q: CGFloat = 0.6
            let zc = 16.5 / q + ph * 2, zr = (3 - ph * 4) / q
            let a = sin(ph * .pi)
            let col = Theme.starlight.withAlphaComponent(a)
            epx(zc, zr, 4, 1, col, scale: q); epx(zc + 2, zr + 1, 1, 1, col, scale: q)
            epx(zc + 1, zr + 2, 1, 1, col, scale: q); epx(zc, zr + 3, 4, 1, col, scale: q)
        case .love:
            let ph = CGFloat((mt * 0.8).truncatingRemainder(dividingBy: 1))
            let q: CGFloat = 0.6
            let c = 16.5 / q, r = (4 - ph * 5) / q
            let col = Theme.heart.withAlphaComponent(1 - ph)
            epx(c, r, 1, 1, col, scale: q); epx(c + 2, r, 1, 1, col, scale: q)
            epx(c, r + 1, 3, 1, col, scale: q); epx(c + 1, r + 2, 1, 1, col, scale: q)
        case .worried:
            let ph = CGFloat((t * 0.9).truncatingRemainder(dividingBy: 1))
            epx(1, -0.5 + ph * 2, 1, 1, Theme.cyan)
            epx(1, 0.5 + ph * 2, 1, 1, Theme.cyan.withAlphaComponent(0.6))
        case .cool:
            if mt > 0.6, mt < 1.6, Int(mt * 10) % 2 == 0 { epx(13, 1.6, 1, 1, NSColor.white) }
        case .wave:
            if Int(t * 7) % 2 == 1 { epx(16.6, 0.5, 0.6, 0.6, Theme.starlight); epx(17.4, 1.6, 0.6, 0.6, Theme.starlight) }
        case .dizzy:
            for i in 0..<3 {
                let a = t * 4 + Double(i) * 2.094
                let c = 7.5 + 9.5 * CGFloat(cos(a)), r = 1 + 0.9 * CGFloat(sin(a))
                epx(c, r, 1, 1, i == 1 ? Theme.starlight : Theme.cyan)
            }
        case .party:
            epx(7, -1, 2, 1, Theme.amber)
            epx(6, 0, 4, 1, Theme.nebula); epx(5, 1, 6, 1, Theme.heart)
            let colors = [Theme.amber, Theme.green, Theme.cyan, Theme.heart, Theme.starlight]
            for i in 0..<12 {
                let seed = Double(i) * 7.31
                let fall = ((mt * (1.1 + Double(i % 4) * 0.25) + seed.truncatingRemainder(dividingBy: 1)).truncatingRemainder(dividingBy: 1.4))
                let c = CGFloat((seed * 13).truncatingRemainder(dividingBy: 22)) - 3 + CGFloat(sin(mt * 3 + seed)) * 0.8
                let r = CGFloat(fall) * 10 - 4
                epx(c, r, 0.7, 0.7, colors[i % colors.count])
            }
        case .jam:
            for i in 0..<2 {
                let ph = CGFloat((mt * 0.9 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1))
                let q: CGFloat = 0.6
                let c = (16.4 + CGFloat(i) * 1.6) / q, r = (5 - ph * 7) / q
                let col = (i == 0 ? Theme.starlight : Theme.cyan).withAlphaComponent(1 - ph)
                epx(c, r + 3, 2, 2, col, scale: q); epx(c + 1, r, 1, 3, col, scale: q); epx(c + 2, r, 1, 1, col, scale: q)
            }
        case .coffee:
            epx(15.5, 3, 3, 3, Theme.starlight); epx(16, 3.5, 2, 1, Theme.rgb(0x6B4226)); epx(18.5, 3.6, 0.8, 1.6, Theme.starlight)
            for i in 0..<2 {
                let ph = CGFloat((mt * 0.7 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1))
                epx(16 + CGFloat(i) + CGFloat(sin(Double(ph) * 6)) * 0.4, 2 - ph * 3, 0.6, 0.6, NSColor(white: 1, alpha: 0.6 * (1 - ph)))
            }
        case .charged:
            let y: CGFloat = Int(t * 8) % 2 == 0 ? 0 : -0.3
            for (c, r) in [(18, 0), (17.5, 1), (17, 2), (17, 3), (18, 3), (18.5, 3), (18, 4), (17.5, 5)] as [(CGFloat, CGFloat)] {
                epx(c, r + y, 1, 1, Theme.amber)
            }
        case .working:
            let glyphs = ["·", "✧", "✦", "❖", "✦", "✧"]
            let g = glyphs[Int(t * 8) % glyphs.count]
            ctx.setShouldAntialias(true)
            drawText(g, font: Theme.font(p * 4, .bold), color: Theme.accent,
                     in: NSRect(x: base.x + 16.2 * p, y: base.y - p * 1.2, width: p * 5, height: p * 6))
            ctx.setShouldAntialias(false)
        default: break
        }
    }

    private func tickIdle(_ t: Double) {
        if t > nextBlink {
            blinkStart = t
            nextBlink = t + Double.random(in: 2.4...5.5)
            if Double.random(in: 0...1) < 0.15 { nextBlink = t + 0.3 }
        }
        if t > nextLook {
            nextLook = t + Double.random(in: 1.4...4)
            lookX = mood == .idle || mood == .worried ? [0, 0, -1, 1].randomElement()! : 0
        }
        if mood == .idle, t > nextWiggle {
            wiggleUntil = t + 0.35
            nextWiggle = t + Double.random(in: 5...10)
        }
    }

    static func drawHat(_ ctx: CGContext, origin o: CGPoint, p: CGFloat, alpha: CGFloat = 1) {
        func px(_ c: Int, _ r: Int, _ w: Int, _ h: Int, _ color: NSColor) {
            ctx.setFillColor(color.withAlphaComponent(alpha).cgColor)
            ctx.fill(CGRect(x: o.x + CGFloat(c) * p, y: o.y + CGFloat(r) * p, width: CGFloat(w) * p, height: CGFloat(h) * p))
        }
        px(5, -2, 6, 1, Theme.rgb(0xF5C451))
        px(3, -1, 10, 1, Theme.rgb(0xF5C451))
        px(1, 0, 14, 1, Theme.rgb(0xE0A82E))
        px(7, -2, 2, 2, Theme.rgb(0xFFE08A))
    }

    static func icon(height: CGFloat, mood: Mood = .idle) -> NSImage {
        let p = max(1, (height / CGFloat(rows) * 2).rounded(.down) / 2)
        let w = CGFloat(cols) * p, h = CGFloat(rows) * p
        let size = NSSize(width: max(w, height), height: height)
        let c = Agy()
        c.mood = mood
        c.nextBlink = .greatestFiniteMagnitude
        c.nextLook = .greatestFiniteMagnitude
        c.nextWiggle = .greatestFiniteMagnitude
        return NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            c.draw(ctx: ctx, origin: CGPoint(x: (size.width - w) / 2, y: ((height - h) / 2).rounded(.down)), p: p, t: 0)
            return true
        }
    }
}

/// Hosts Agy inside a widget and animates it at the app's frame rate.
final class AgyView: NSView {
    let agy = Agy()
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var pixel: CGFloat { max(1, ((bounds.height - 4) / CGFloat(Agy.rows) * 2).rounded(.down) / 2) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let p = pixel
        let h = CGFloat(Agy.rows) * p
        let originX = ((bounds.width - CGFloat(Agy.cols + 3) * p) / 2 * 2).rounded() / 2
        let originY = ((bounds.height - h) / 2 * 2).rounded() / 2
        agy.draw(ctx: ctx, origin: CGPoint(x: originX, y: originY), p: p)
    }
}
