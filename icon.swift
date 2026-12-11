import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius)
}

func gradient(_ shape: NSBezierPath, from start: NSColor, to end: NSColor, angle: CGFloat) {
    NSGradient(starting: start, ending: end)?.draw(in: shape, angle: angle)
}

func drawMark() {
    let tile = rounded(7, 7, 114, 114, 27)
    gradient(tile, from: color(0.10, 0.18, 0.57), to: color(0.22, 0.56, 0.90), angle: 72)
    let rim = rounded(7.7, 7.7, 112.6, 112.6, 26.3)
    color(0.72, 0.87, 1, 0.5).setStroke()
    rim.lineWidth = 1.35
    rim.stroke()

    color(0.05, 0.13, 0.37, 0.28).setFill()
    rounded(23, 32, 70, 58, 12).fill()
    let menu = rounded(21, 38, 70, 58, 11)
    gradient(menu, from: color(0.70, 0.84, 1), to: color(0.98, 0.99, 1), angle: 90)

    color(0.22, 0.44, 0.79).setFill()
    rounded(32, 78, 34, 4, 2).fill()
    color(0.39, 0.56, 0.81).setFill()
    rounded(32, 65, 25, 4, 2).fill()
    rounded(32, 52, 20, 4, 2).fill()

    let pointer = NSBezierPath()
    let points: [(CGFloat, CGFloat)] = [(65,73), (65,27), (76,38), (84,22), (92,26), (84,42), (103,43)]
    pointer.move(to: NSPoint(x: points[0].0, y: points[0].1))
    for (x, y) in points.dropFirst() { pointer.line(to: NSPoint(x: x, y: y)) }
    pointer.close()
    pointer.lineJoinStyle = .round
    pointer.lineWidth = 4
    color(0.89, 0.98, 1).setStroke()
    pointer.stroke()
    gradient(pointer, from: color(0.04, 0.58, 0.73), to: color(0.04, 0.31, 0.67), angle: 90)
}

for logical in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = logical * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 128)
        transform.concat()
        drawMark()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let filename = "icon_\(logical)x\(logical)\(suffix).png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(filename))
    }
}
