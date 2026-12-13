import AppKit

let folder = "/tmp/Monster.iconset"
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for side in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = side * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let factor = CGFloat(pixels) / 100
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        let tile = NSBezierPath(roundedRect: NSRect(x: 8, y: 8, width: 84, height: 84), xRadius: 20, yRadius: 20)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.28)
        shadow.shadowOffset = .init(width: 0, height: -2 * factor)
        shadow.shadowBlurRadius = 3 * factor
        shadow.set()
        NSColor.white.setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor(srgbRed: 0.94, green: 0.91, blue: 0.84, alpha: 1), ending: .white)!.draw(
            in: tile, angle: 90)
        let path = NSBezierPath()
        path.move(to: .init(x: 20, y: 33))
        path.curve(to: .init(x: 24, y: 57), controlPoint1: .init(x: 16, y: 41), controlPoint2: .init(x: 21, y: 51))
        path.curve(to: .init(x: 26, y: 75), controlPoint1: .init(x: 21, y: 63), controlPoint2: .init(x: 24, y: 73))
        path.curve(to: .init(x: 39, y: 68), controlPoint1: .init(x: 29, y: 77), controlPoint2: .init(x: 36, y: 68))
        path.curve(to: .init(x: 61, y: 68), controlPoint1: .init(x: 45, y: 71), controlPoint2: .init(x: 55, y: 71))
        path.curve(to: .init(x: 74, y: 75), controlPoint1: .init(x: 64, y: 68), controlPoint2: .init(x: 71, y: 77))
        path.curve(to: .init(x: 76, y: 57), controlPoint1: .init(x: 76, y: 73), controlPoint2: .init(x: 79, y: 63))
        path.curve(to: .init(x: 80, y: 33), controlPoint1: .init(x: 79, y: 51), controlPoint2: .init(x: 84, y: 41))
        path.curve(to: .init(x: 20, y: 33), controlPoint1: .init(x: 74, y: 20), controlPoint2: .init(x: 26, y: 20))
        path.close()
        NSColor(srgbRed: 0.15, green: 0.12, blue: 0.10, alpha: 1).setFill()
        path.fill()
        NSColor.white.setFill()
        for x in [36, 57] { NSBezierPath(ovalIn: NSRect(x: x, y: 47, width: 7, height: 10)).fill() }
        NSBezierPath(roundedRect: NSRect(x: 30, y: 34, width: 40, height: 5), xRadius: 2.5, yRadius: 2.5).fill()
        let data = bitmap.representation(using: .png, properties: [:])!
        try data.write(to: URL(fileURLWithPath: "\(folder)/icon_\(side)x\(side)\(scale == 2 ? "@2x" : "").png"))
    }
}
