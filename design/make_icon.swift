// Renders Unweave's app icon: one thread that fans out into five coloured strands.
// Usage: swiftc -parse-as-library make_icon.swift -o /tmp/mkicon && /tmp/mkicon out_dir
import AppKit

@main struct MakeIcon {
    static func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
    }

    static func render(_ px: Int) -> Data {
        let s = CGFloat(px)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: s / 1024, y: s / 1024)
        // macOS icon grid: 824 pt rounded square centred in 1024, corner ~185
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let path = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0x000000, 0.45))
        ctx.addPath(path); ctx.setFillColor(color(0x121214)); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let grad = CGGradient(colorsSpace: cs, colors: [color(0x26262c), color(0x121214)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

        let strands: [(UInt32, CGFloat, CGFloat, CGFloat)] = [  // colour, end height, wave amp, wave cycles
            (0xff6f91, 270, 30, 2.0),   // vocals
            (0xffb340, 135, 24, 3.0),   // drums
            (0x5fd08a, 0, 30, 2.5),     // guitar
            (0x5ab8ff, -135, 24, 1.5),  // piano
            (0x8c7bff, -270, 30, 1.0),  // bass
        ]
        let y0: CGFloat = 512, xSplit: CGFloat = 390, xEnd: CGFloat = 850
        ctx.setLineCap(.round)
        // the single thread coming in
        ctx.setStrokeColor(color(0xff7a45)); ctx.setLineWidth(46)
        ctx.move(to: CGPoint(x: 170, y: y0)); ctx.addLine(to: CGPoint(x: xSplit + 2, y: y0)); ctx.strokePath()
        for (hex, dy, amp, cycles) in strands {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: xSplit, y: y0))
            for i in 1...120 {
                let t = CGFloat(i) / 120
                let x = xSplit + (xEnd - xSplit) * t
                let ease = t * t * (3 - 2 * t)               // fan out smoothly
                let wave = sin(t * cycles * 2 * .pi) * amp * min(1, t * 2.2)
                p.addLine(to: CGPoint(x: x, y: y0 + dy * ease + wave))
            }
            ctx.addPath(p); ctx.setStrokeColor(color(hex)); ctx.setLineWidth(30); ctx.strokePath()
        }
        // knot where the thread splits
        ctx.setFillColor(color(0xff7a45))
        ctx.fillEllipse(in: CGRect(x: xSplit - 36, y: y0 - 36, width: 72, height: 72))
        ctx.restoreGState()
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        return rep.representation(using: .png, properties: [:])!
    }

    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        let set = out.appendingPathComponent("AppIcon.iconset")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        try render(1024).write(to: out.appendingPathComponent("icon-1024.png"))
        for base in [16, 32, 128, 256, 512] {
            try render(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
            try render(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
        }
    }
}
