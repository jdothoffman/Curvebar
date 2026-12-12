// Draws the app icon at every size the asset catalog needs.  Usage: swift scripts/make-icon.swift
import AppKit

let folder = URL(filePath: "App/Assets.xcassets/AppIcon.appiconset")

func draw(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(
        starting: NSColor(srgbRed: 0.17, green: 0.20, blue: 0.27, alpha: 1),
        ending: NSColor(srgbRed: 0.06, green: 0.07, blue: 0.10, alpha: 1))!.draw(in: tile, angle: -90)
    tile.addClip()

    // Three fader tracks, with the curve passing through their knobs.
    let knobs = [NSPoint(x: 300, y: 600), NSPoint(x: 512, y: 410), NSPoint(x: 724, y: 640)]
    NSColor(white: 1, alpha: 0.14).setFill()
    for knob in knobs {
        NSBezierPath(roundedRect: NSRect(x: knob.x - 14, y: 270, width: 28, height: 484), xRadius: 14, yRadius: 14).fill()
    }
    let curve = NSBezierPath()
    curve.move(to: NSPoint(x: 60, y: 470))
    curve.curve(to: knobs[0], controlPoint1: NSPoint(x: 160, y: 470), controlPoint2: NSPoint(x: 210, y: 600))
    curve.curve(to: knobs[1], controlPoint1: NSPoint(x: 390, y: 600), controlPoint2: NSPoint(x: 420, y: 410))
    curve.curve(to: knobs[2], controlPoint1: NSPoint(x: 604, y: 410), controlPoint2: NSPoint(x: 634, y: 640))
    curve.curve(to: NSPoint(x: 964, y: 520), controlPoint1: NSPoint(x: 814, y: 640), controlPoint2: NSPoint(x: 864, y: 520))
    curve.lineWidth = 34
    NSColor(srgbRed: 0.25, green: 0.78, blue: 0.95, alpha: 1).setStroke()
    curve.stroke()
    NSColor.white.setFill()
    for knob in knobs { NSBezierPath(ovalIn: NSRect(x: knob.x - 54, y: knob.y - 54, width: 108, height: 108)).fill() }
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)@\(scale)x.png"
        try draw(pixels: points * scale).write(to: folder.appending(path: name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: folder.appending(path: "Contents.json"))
