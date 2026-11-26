import AppKit

/// Clickable frame of one rendered segment, expressed in image points.
struct SegmentFrame: Equatable {
    /// Metric category represented by the segment.
    let kind: MetricKind

    /// Left offset of the segment inside the rendered image.
    let x: CGFloat

    /// Width of the segment.
    let width: CGFloat
}

/// Rendered menu bar image paired with the segment frames needed for
/// click hit-testing.
struct StatusBarImage {
    /// Template image assigned to the status bar button.
    let image: NSImage

    /// Clickable segment frames in image point coordinates.
    let frames: [SegmentFrame]
}

/// Draws the compact two-line menu bar representation of the enabled
/// metrics into a template image. Every segment places its value and label
/// at explicit coordinates so baselines always align across segments, and
/// thin vertical divider bars separate adjacent segments.
enum StatusBarImageRenderer {

    /// Typography and spacing constants tuned to the reference design and
    /// the 22-point content height of a standard menu bar button.
    private enum Layout {
        static let topFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
        static let bottomFont = NSFont.systemFont(ofSize: 8, weight: .regular)

        /// Single font shared by both rate lines of the network and disk
        /// segments so their typography and occupied width stay uniform.
        static let rateFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
        static let placeholderFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        /// Minimal edge inset inside the template image; the status bar
        /// button already supplies its own system margin, so a large value
        /// here would double the visible horizontal padding.
        static let sidePadding: CGFloat = 2
        static let segmentGap: CGFloat = 6
        static let dividerWidth: CGFloat = 1
        static let dividerVerticalInset: CGFloat = 2
        static let verticalInset: CGFloat = 0.5
        static let lineGap: CGFloat = 0
        static let placeholder = "MiniStats"
    }

    /// Fixed sizing templates. Segment widths are derived from these rather
    /// than live values, guaranteeing the bar never reflows as readings
    /// change. The rate template covers the widest realistic M/s string;
    /// G/s strings are shorter once the unit switches.
    private enum Sizing {
        static let percentTemplate = "100%"
        static let rateTemplate = "999.9 M/s"
    }

    /// One segment's resolved text lines, fonts and fixed width.
    private struct SegmentLayout {
        let kind: MetricKind
        let topText: String
        let bottomText: String
        let topFont: NSFont
        let bottomFont: NSFont
        let width: CGFloat
    }

    /// One fully positioned segment, ready for the drawing closure.
    private struct PlacedSegment {
        let frame: SegmentFrame
        let topText: String
        let bottomText: String
        let topFont: NSFont
        let bottomFont: NSFont
        let dividerX: CGFloat?
    }

    /// Renders the status bar image for the given enabled metrics.
    /// - Parameters:
    ///   - kinds: Enabled metric kinds in canonical order.
    ///   - snapshot: Latest system-level readings.
    ///   - textColor: Text color; black for production template images,
    ///     overridden only by visual preview tests.
    ///   - dividerAlpha: Opacity of the divider bars.
    /// - Returns: Rendered image and segment frames.
    static func render(kinds: [MetricKind],
                       snapshot: SystemSnapshot,
                       textColor: NSColor = .black,
                       dividerAlpha: CGFloat = 0.35) -> StatusBarImage {
        if kinds.isEmpty {
            return renderPlaceholder(textColor: textColor)
        }

        let segments = kinds.map { makeLayout(for: $0, snapshot: snapshot) }
        let contentHeight = Layout.verticalInset * 2
            + Self.lineHeight(of: Layout.bottomFont)
            + Layout.lineGap
            + Self.lineHeight(of: Layout.topFont)
        let height = ceil(contentHeight)

        var totalWidth = Layout.sidePadding * 2
        for (index, segment) in segments.enumerated() {
            if index > 0 {
                totalWidth += Layout.segmentGap * 2 + Layout.dividerWidth
            }
            totalWidth += segment.width
        }
        let size = NSSize(width: ceil(totalWidth), height: height)

        var placed: [PlacedSegment] = []
        var cursorX = Layout.sidePadding
        for (index, segment) in segments.enumerated() {
            var dividerX: CGFloat?
            if index > 0 {
                let divider = cursorX + Layout.segmentGap
                dividerX = divider
                cursorX = divider + Layout.dividerWidth + Layout.segmentGap
            }
            placed.append(
                PlacedSegment(
                    frame: SegmentFrame(
                        kind: segment.kind,
                        x: cursorX,
                        width: segment.width
                    ),
                    topText: segment.topText,
                    bottomText: segment.bottomText,
                    topFont: segment.topFont,
                    bottomFont: segment.bottomFont,
                    dividerX: dividerX
                )
            )
            cursorX += segment.width
        }

        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.clear.setFill()
            rect.fill()

            let bottomBoxY = Layout.verticalInset
            let topBoxY = bottomBoxY + Self.lineHeight(of: Layout.bottomFont) + Layout.lineGap

            for segment in placed {
                if let dividerX = segment.dividerX {
                    let dividerRect = NSRect(
                        x: dividerX,
                        y: Layout.dividerVerticalInset,
                        width: Layout.dividerWidth,
                        height: rect.height - Layout.dividerVerticalInset * 2
                    )
                    textColor.withAlphaComponent(dividerAlpha).setFill()
                    dividerRect.fill()
                }

                // Center each line vertically inside the standard top or
                // bottom line box so mixed font sizes stay visually aligned.
                let topLineY = topBoxY
                    + (Self.lineHeight(of: Layout.topFont)
                       - Self.lineHeight(of: segment.topFont)) / 2
                let bottomLineY = bottomBoxY
                    + (Self.lineHeight(of: Layout.bottomFont)
                       - Self.lineHeight(of: segment.bottomFont)) / 2

                drawCentered(segment.topText,
                             at: segment.frame.x,
                             width: segment.frame.width,
                             y: topLineY,
                             font: segment.topFont,
                             color: textColor)
                drawCentered(segment.bottomText,
                             at: segment.frame.x,
                             width: segment.frame.width,
                             y: bottomLineY,
                             font: segment.bottomFont,
                             color: textColor)
            }
            return true
        }
        image.isTemplate = true
        return StatusBarImage(image: image, frames: placed.map(\.frame))
    }

    /// Returns the typographic line height of an AppKit font.
    /// - Parameter font: Font to measure.
    /// - Returns: Ascender minus descender, i.e. the occupied line height.
    private static func lineHeight(of font: NSFont) -> CGFloat {
        font.ascender - font.descender
    }

    /// Resolves the two text lines, fonts and fixed width of one metric
    /// segment. Widths are computed from constant sizing templates, never
    /// from live readings, so the overall bar width stays stable.
    /// - Parameters:
    ///   - kind: Metric category.
    ///   - snapshot: Latest system-level readings.
    /// - Returns: Measured segment layout.
    private static func makeLayout(for kind: MetricKind,
                                   snapshot: SystemSnapshot) -> SegmentLayout {
        let topText: String
        let bottomText: String
        let topFont: NSFont
        let bottomFont: NSFont
        let width: CGFloat

        switch kind {
        case .cpu:
            topText = Format.percentClamped(snapshot.cpu?.usagePercent ?? 0)
            bottomText = "CPU"
            topFont = Layout.topFont
            bottomFont = Layout.bottomFont
            width = fixedWidth(
                templates: [Sizing.percentTemplate],
                font: Layout.topFont,
                extraTemplates: ["CPU"],
                extraFont: Layout.bottomFont
            )
        case .memory:
            topText = Format.percentClamped(snapshot.memory?.usagePercent ?? 0)
            bottomText = "MEM"
            topFont = Layout.topFont
            bottomFont = Layout.bottomFont
            width = fixedWidth(
                templates: [Sizing.percentTemplate],
                font: Layout.topFont,
                extraTemplates: ["MEM"],
                extraFont: Layout.bottomFont
            )
        case .network:
            topText = "↑ " + Format.rate(snapshot.network?.uploadBytesPerSecond ?? 0)
            bottomText = "↓ " + Format.rate(snapshot.network?.downloadBytesPerSecond ?? 0)
            topFont = Layout.rateFont
            bottomFont = Layout.rateFont
            width = fixedWidth(
                templates: ["↑ " + Sizing.rateTemplate, "↓ " + Sizing.rateTemplate],
                font: Layout.rateFont
            )
        case .disk:
            topText = "R " + Format.rate(snapshot.disk?.readBytesPerSecond ?? 0)
            bottomText = "W " + Format.rate(snapshot.disk?.writeBytesPerSecond ?? 0)
            topFont = Layout.rateFont
            bottomFont = Layout.rateFont
            width = fixedWidth(
                templates: ["R " + Sizing.rateTemplate, "W " + Sizing.rateTemplate],
                font: Layout.rateFont
            )
        }

        return SegmentLayout(
            kind: kind,
            topText: topText,
            bottomText: bottomText,
            topFont: topFont,
            bottomFont: bottomFont,
            width: width
        )
    }

    /// Measures the widest template string and rounds up to a fixed
    /// segment width.
    /// - Parameters:
    ///   - templates: Template strings measured with the primary font.
    ///   - font: Primary font.
    ///   - extraTemplates: Additional templates measured with another font.
    ///   - extraFont: Font used for the additional templates.
    /// - Returns: Ceiled width that fits every template.
    private static func fixedWidth(templates: [String],
                                   font: NSFont,
                                   extraTemplates: [String] = [],
                                   extraFont: NSFont? = nil) -> CGFloat {
        let primary = templates.map {
            ($0 as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        let secondary = extraTemplates.map {
            ($0 as NSString).size(withAttributes: [.font: extraFont ?? font]).width
        }.max() ?? 0
        return ceil(max(primary, secondary))
    }

    /// Draws one text line centered horizontally inside a segment.
    /// - Parameters:
    ///   - text: Text to draw.
    ///   - segmentX: Left offset of the segment.
    ///   - segmentWidth: Width of the segment.
    ///   - y: Line origin Y in the flipped=false coordinate space.
    ///   - font: Font used for the line.
    ///   - color: Text color.
    private static func drawCentered(_ text: String,
                                     at segmentX: CGFloat,
                                     width segmentWidth: CGFloat,
                                     y: CGFloat,
                                     font: NSFont,
                                     color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let textWidth = (text as NSString).size(withAttributes: attributes).width
        let point = NSPoint(x: segmentX + (segmentWidth - textWidth) / 2, y: y)
        (text as NSString).draw(at: point, withAttributes: attributes)
    }

    /// Renders the placeholder image shown when every monitor is disabled.
    /// - Parameter textColor: Text color.
    /// - Returns: Single-line placeholder image without clickable frames.
    private static func renderPlaceholder(textColor: NSColor) -> StatusBarImage {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Layout.placeholderFont,
            .foregroundColor: textColor
        ]
        let textSize = (Layout.placeholder as NSString).size(withAttributes: attributes)
        let size = NSSize(
            width: ceil(textSize.width + Layout.sidePadding * 2),
            height: ceil(textSize.height + Layout.verticalInset * 2)
        )

        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.clear.setFill()
            rect.fill()
            let point = NSPoint(
                x: Layout.sidePadding,
                y: (rect.height - textSize.height) / 2
            )
            (Layout.placeholder as NSString).draw(at: point, withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return StatusBarImage(image: image, frames: [])
    }
}
