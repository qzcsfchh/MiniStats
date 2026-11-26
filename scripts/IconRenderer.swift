import AppKit

// IconRenderer.swift - Renders the MiniStats app icon as a 1024-point PNG.
// Usage: swift scripts/IconRenderer.swift <output-path>

/// Side length of the master icon canvas in points.
private let canvasSize: CGFloat = 1024

/// Inset of the rounded-rectangle background from the canvas edge.
private let backgroundInset: CGFloat = 92

/// Corner radius of the rounded-rectangle background.
private let backgroundRadius: CGFloat = 188

/// Width of every glyph bar.
private let barWidth: CGFloat = 92

/// Horizontal gap between neighboring glyph bars.
private let barGap: CGFloat = 44

/// Bottom baseline shared by every glyph bar.
private let barBaseline: CGFloat = 668

/// Bar heights ordered left to right; the rhythm suggests live metrics.
private let barHeights: [CGFloat] = [160, 280, 210, 360]

/// Glyph colors ordered left to right: CPU, memory, network, disk.
private let barColors = [
    NSColor(calibratedRed: 0.37, green: 0.65, blue: 0.98, alpha: 1),
    NSColor(calibratedRed: 0.20, green: 0.83, blue: 0.60, alpha: 1),
    NSColor(calibratedRed: 0.98, green: 0.75, blue: 0.14, alpha: 1),
    NSColor(calibratedRed: 0.97, green: 0.44, blue: 0.44, alpha: 1)
]

/// Creates the dark vertical gradient used for the icon background.
/// - Parameter frame: Rectangle the gradient is clipped to.
/// - Returns: Configured gradient instance.
private func makeBackgroundGradient(in frame: NSRect) -> NSGradient {
    let top = NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.22, alpha: 1)
    let bottom = NSColor(calibratedRed: 0.05, green: 0.07, blue: 0.11, alpha: 1)
    return NSGradient(starting: top, ending: bottom)!
}

/// Draws the rounded-rectangle background and clips further drawing to it.
/// - Returns: The background rectangle geometry.
@discardableResult
private func drawBackground() -> NSRect {
    let frame = NSRect(
        x: backgroundInset,
        y: backgroundInset,
        width: canvasSize - backgroundInset * 2,
        height: canvasSize - backgroundInset * 2
    )
    let path = NSBezierPath(
        roundedRect: frame,
        xRadius: backgroundRadius,
        yRadius: backgroundRadius
    )
    path.addClip()
    makeBackgroundGradient(in: frame).draw(in: frame, angle: -90)

    // Soft top highlight gives the flat surface a subtle physical depth.
    let highlight = NSGradient(
        colors: [
            NSColor(white: 1, alpha: 0.10),
            NSColor(white: 1, alpha: 0)
        ]
    )!
    highlight.draw(
        in: NSRect(x: frame.minX, y: frame.midY,
                   width: frame.width, height: frame.height / 2),
        angle: -90
    )
    return frame
}

/// Draws the four metric bars with rounded caps and a shared baseline.
private func drawBars() {
    let totalWidth = barWidth * CGFloat(barHeights.count)
        + barGap * CGFloat(barHeights.count - 1)
    var x = (canvasSize - totalWidth) / 2

    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.30)
    shadow.shadowBlurRadius = 18
    shadow.shadowOffset = NSSize(width: 0, height: -8)
    shadow.set()

    for (index, height) in barHeights.enumerated() {
        let rect = NSRect(
            x: x,
            y: barBaseline - height,
            width: barWidth,
            height: height
        )
        let bar = NSBezierPath(
            roundedRect: rect,
            xRadius: barWidth / 2,
            yRadius: barWidth / 2
        )
        barColors[index].setFill()
        bar.fill()
        x += barWidth + barGap
    }
}

/// Renders the full icon and writes it as a PNG file. A bitmap-backed
/// graphics context pins the output to exact 1024x1024 pixels regardless of
/// the host display's backing scale factor.
/// - Parameter outputURL: Destination path of the 1024-point PNG.
private func render(to outputURL: URL) throws {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(canvasSize),
        pixelsHigh: Int(canvasSize),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    drawBackground()
    drawBars()
    NSGraphicsContext.restoreGraphicsState()

    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Failed to rasterize the icon bitmap")
    }
    try png.write(to: outputURL)
}

/// Resolves the output PNG path from the process arguments. Some Swift
/// toolchains forward raw frontend flags and place user arguments after a
/// "--" separator, so the first element following that separator wins.
/// - Returns: Absolute output path, or nil when missing.
private func resolveOutputPath() -> String? {
    let arguments = CommandLine.arguments
    if let separatorIndex = arguments.firstIndex(of: "--"),
       separatorIndex + 1 < arguments.count {
        return arguments[separatorIndex + 1]
    }
    // Standard toolchains expose only the script path plus the user argument.
    return arguments.count >= 2 ? arguments.last : nil
}

// Command-line entry point: the first user argument is the output PNG path.
guard let outputPath = resolveOutputPath() else {
    fputs("Usage: swift IconRenderer.swift <output-path>\n", stderr)
    exit(2)
}
try render(to: URL(fileURLWithPath: outputPath))
