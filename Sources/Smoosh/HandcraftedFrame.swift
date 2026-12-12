import AppKit
import HandcraftedAssets

@MainActor
final class HandcraftedFrame: NSView {
    private static let edge: CGFloat = 12
    private static let headerHeight: CGFloat = 52
    private static let graphite = NSColor(srgbRed: 0x36 / 255.0, green: 0x31 / 255.0, blue: 0x2D / 255.0, alpha: 1)
    private static let screen = NSColor(srgbRed: 0x21 / 255.0, green: 0x1F / 255.0, blue: 0x1D / 255.0, alpha: 1)
    private static let texture = HandcraftedAssets.image("graphite")?.cgImage(
        forProposedRect: nil, context: nil, hints: nil
    )
    private static let wordmark = HandcraftedAssets.image("wordmark")
    private let well = NSView()
    private let titlebar = TitlebarDragRegion()

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    init(frame: NSRect, terminal: NSView) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize

        titlebar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: Self.headerHeight)
        titlebar.autoresizingMask = [.width]
        addSubview(titlebar)

        well.frame = NSRect(x: Self.edge, y: Self.headerHeight, width: bounds.width - 2 * Self.edge,
                            height: bounds.height - Self.headerHeight - Self.edge)
        well.autoresizingMask = [.width, .height]
        well.wantsLayer = true
        well.layer?.cornerRadius = 9
        well.layer?.masksToBounds = true
        well.layer?.backgroundColor = Self.screen.cgColor
        addSubview(well)

        terminal.frame = well.bounds
        terminal.autoresizingMask = [.width, .height]
        well.addSubview(terminal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Smoosh windows are created in code")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: dirtyRect)
        context.setFillColor(Self.screen.cgColor)
        context.fill(bounds)

        let recess = well.frame.insetBy(dx: -3, dy: -3)
        let furniture = CGMutablePath()
        furniture.addRect(bounds)
        furniture.addRoundedRect(in: well.frame, cornerWidth: 9, cornerHeight: 9)

        context.saveGState()
        context.addPath(furniture)
        context.clip(using: .evenOdd)
        context.setFillColor(Self.graphite.cgColor)
        context.fill(bounds)
        if let texture = Self.texture {
            context.interpolationQuality = .high
            context.draw(texture, in: CGRect(x: 0, y: 0, width: 320, height: 324), byTiling: true)
        }

        // Soft light from the upper left brings out the raked clay grain.
        shade(context, from: CGPoint(x: 0, y: 0), to: CGPoint(x: bounds.width * 0.66, y: bounds.height),
              colors: [warm(0.13), clear, dark(0.3)])
        drawRim(context)
        drawTitlebar(context)

        // The bevel sits outside the flat well and stays clear of terminal pixels.
        let bevel = rounded(recess, 12)
        context.saveGState()
        context.addPath(bevel)
        context.clip()
        shade(context, from: CGPoint(x: recess.minX, y: recess.minY),
              to: CGPoint(x: recess.minX + 16, y: recess.maxY), colors: [dark(0.92), dark(0.7), warm(0.13)])
        context.restoreGState()
        stroke(context, bevel, color: dark(0.6))
        context.restoreGState()
    }

    private func drawRim(_ context: CGContext) {
        let inset = bounds.insetBy(dx: 2, dy: 2)
        let rim = CGMutablePath()
        rim.move(to: CGPoint(x: 19, y: 2.5))
        rim.addCurve(to: CGPoint(x: inset.maxX - 18, y: 3),
                     control1: CGPoint(x: inset.width * 0.26, y: 0.6),
                     control2: CGPoint(x: inset.width * 0.76, y: 4.5))
        rim.addQuadCurve(to: CGPoint(x: inset.maxX, y: 19), control: CGPoint(x: inset.maxX - 1, y: 3))
        rim.addLine(to: CGPoint(x: inset.maxX - 0.5, y: inset.maxY - 18))
        rim.addQuadCurve(to: CGPoint(x: inset.maxX - 20, y: inset.maxY),
                         control: CGPoint(x: inset.maxX - 0.5, y: inset.maxY + 1))
        rim.addCurve(to: CGPoint(x: 20, y: inset.maxY - 0.5),
                     control1: CGPoint(x: inset.width * 0.72, y: inset.maxY - 1.8),
                     control2: CGPoint(x: inset.width * 0.24, y: inset.maxY + 1))
        rim.addQuadCurve(to: CGPoint(x: 2.5, y: inset.maxY - 19), control: CGPoint(x: 2.5, y: inset.maxY))
        rim.addLine(to: CGPoint(x: 2.5, y: 19))
        rim.addQuadCurve(to: CGPoint(x: 19, y: 2.5), control: CGPoint(x: 2.5, y: 3))
        rim.closeSubpath()

        context.saveGState()
        context.addPath(rim)
        context.replacePathWithStrokedPath()
        context.clip()
        shade(context, from: .zero, to: CGPoint(x: inset.maxX * 0.8, y: inset.maxY),
              colors: [warm(0.34), clear, dark(0.72)])
        context.restoreGState()
    }

    private func drawTitlebar(_ context: CGContext) {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window?.standardWindowButton($0) }
            .filter { !$0.isHiddenOrHasHiddenAncestor }
            .map { $0.convert($0.bounds, to: self) }
        let center = buttons.first?.midY ?? 21
        let image = CGRect(x: (buttons.last?.maxX ?? Self.edge) + 15, y: center - 13.5, width: 91, height: 27)
        let bar = CGRect(x: 5, y: 3, width: bounds.width - 10, height: Self.headerHeight - 8)
        let clay = rounded(bar, 12)
        let controls = rounded(CGRect(x: bar.minX, y: bar.minY, width: image.maxX + 9, height: bar.height), 12)

        context.saveGState()
        context.addPath(clay)
        context.clip()
        shade(context, from: CGPoint(x: bar.minX, y: bar.minY), to: CGPoint(x: bar.minX + 34, y: bar.maxY),
              colors: [warm(0.13), clear, dark(0.26)])
        context.restoreGState()
        stroke(context, clay, color: dark(0.75))
        stroke(context, controls, color: dark(0.48))

        for button in buttons {
            let socket = button.insetBy(dx: -2.5, dy: -2.5)
            let shape = CGPath(ellipseIn: socket, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0.5, height: -1), blur: 2, color: dark(0.85))
            context.setFillColor(dark(0.83))
            context.addPath(shape)
            context.fillPath()
            context.restoreGState()
            stroke(context, shape, color: warm(0.16))
        }
        Self.wordmark?.draw(in: image, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private func stroke(_ context: CGContext, _ path: CGPath, color: CGColor) {
        context.setStrokeColor(color)
        context.setLineWidth(1)
        context.addPath(path)
        context.strokePath()
    }

    private func shade(_ context: CGContext, from start: CGPoint, to end: CGPoint, colors: [CGColor]) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                        colors: colors as CFArray, locations: nil) else { return }
        context.drawLinearGradient(gradient, start: start, end: end,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private func warm(_ alpha: CGFloat) -> CGColor {
        CGColor(srgbRed: 1, green: 0.87, blue: 0.72, alpha: alpha)
    }

    private func dark(_ alpha: CGFloat) -> CGColor {
        CGColor(srgbRed: 0.07, green: 0.05, blue: 0.04, alpha: alpha)
    }

    private var clear: CGColor { warm(0) }
}

private final class TitlebarDragRegion: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
