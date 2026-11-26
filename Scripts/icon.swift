import AppKit
let source = NSImage(contentsOfFile: CommandLine.arguments[1])!
let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = size * scale
        let art = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: art)
        let c = CGFloat(n)
        let path = NSBezierPath(roundedRect: NSRect(x: c*0.066, y: c*0.066, width: c*0.868, height: c*0.868), xRadius: c*0.21, yRadius: c*0.21)
        NSGradient(starting: NSColor(srgbRed: 0.56, green: 0.16, blue: 0.65, alpha: 1), ending: NSColor(srgbRed: 0.12, green: 0.03, blue: 0.27, alpha: 1))!.draw(in: path, angle: -75)
        let width = c*0.72, height = width*source.size.height/source.size.width
        source.draw(in: NSRect(x: (c-width)/2, y: (c-height)/2, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 1 ? "" : "@2x"
        try art.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
