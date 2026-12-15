import AppKit

let slot = CommandLine.arguments[1]
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let colors: [String: NSColor] = [
    "A": NSColor(srgbRed: 0.10, green: 0.34, blue: 0.68, alpha: 1),
    "B": NSColor(srgbRed: 0.05, green: 0.43, blue: 0.35, alpha: 1),
    "C": NSColor(srgbRed: 0.52, green: 0.25, blue: 0.57, alpha: 1)
]

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let unit = CGFloat(pixels) / 100
        context.cgContext.scaleBy(x: unit, y: unit)
        let plate = NSRect(x: 9, y: 9, width: 82, height: 82)
        colors[slot]!.setFill()
        NSBezierPath(roundedRect: plate, xRadius: 20, yRadius: 20).fill()

        NSColor.white.withAlphaComponent(0.48).setStroke()
        let frame = NSBezierPath(roundedRect: NSRect(x: 22, y: 25, width: 56, height: 50),
                                 xRadius: 8, yRadius: 8)
        frame.lineWidth = 3
        frame.stroke()

        let letter = NSAttributedString(string: slot, attributes: [
            .font: NSFont.systemFont(ofSize: 39, weight: .heavy),
            .foregroundColor: NSColor.white
        ])
        let bounds = letter.size()
        letter.draw(at: NSPoint(x: (100 - bounds.width) / 2, y: (100 - bounds.height) / 2))
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let file = output.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}
