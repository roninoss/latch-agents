import AppKit
import Foundation

let folder = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 1024)
        transform.concat()
        let tile = NSBezierPath(roundedRect: NSRect(x: 48, y: 48, width: 928, height: 928), xRadius: 212, yRadius: 212)
        NSGradient(starting: NSColor(calibratedRed: 0.51, green: 0.44, blue: 0.98, alpha: 1), ending: NSColor(calibratedRed: 0.22, green: 0.18, blue: 0.53, alpha: 1))!.draw(in: tile, angle: -60)
        let shackle = NSBezierPath()
        shackle.move(to: NSPoint(x: 360, y: 505))
        shackle.line(to: NSPoint(x: 360, y: 627))
        shackle.curve(to: NSPoint(x: 664, y: 627), controlPoint1: NSPoint(x: 360, y: 832), controlPoint2: NSPoint(x: 664, y: 832))
        shackle.line(to: NSPoint(x: 664, y: 505))
        shackle.lineWidth = 62
        shackle.lineCapStyle = .round
        NSColor.white.withAlphaComponent(0.94).setStroke()
        shackle.stroke()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: 270, y: 255, width: 484, height: 320), xRadius: 72, yRadius: 72).fill()
        NSColor(calibratedRed: 0.35, green: 0.29, blue: 0.72, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 480, y: 410, width: 64, height: 64)).fill()
        NSBezierPath(roundedRect: NSRect(x: 496, y: 353, width: 32, height: 88), xRadius: 16, yRadius: 16).fill()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
    }
}
