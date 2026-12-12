import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Point coordinates are top-left throughout. Core Text receives a local upright transform.
let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let swatches = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: kit.appending(path: "palette.json")))

func ink(_ name: String) -> CGColor {
    let hex = swatches[name] ?? name
    let value = UInt32(hex.dropFirst(), radix: 16)!
    return CGColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                   green: CGFloat((value >> 8) & 255) / 255,
                   blue: CGFloat(value & 255) / 255, alpha: 1)
}

func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}

func rounded(_ bounds: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func bitmap(_ file: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: file])
    }
    return image
}

func loadMonoFont() throws -> CGFont {
    let url = kit.appending(path: "fonts/JetBrainsMono-Regular.ttf")
    guard let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider) else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
    }
    return font
}

let mono = try loadMonoFont()
let terminalRowHeight: CGFloat = 24
let terminalCellWidth: CGFloat = 9.6

func terminalBaseline(_ row: Int, startingAt firstBaseline: CGFloat) -> CGFloat {
    firstBaseline + CGFloat(row) * terminalRowHeight
}

struct Canvas {
    let cg: CGContext
    let artwork: [String: CGImage]

    init(size: CGSize, scale: Int, artwork: [String: CGImage]) throws {
        guard let context = CGContext(data: nil, width: Int(size.width) * scale,
                                      height: Int(size.height) * scale, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        cg = context
        self.artwork = artwork
        cg.translateBy(x: 0, y: size.height * CGFloat(scale))
        cg.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        cg.interpolationQuality = .high
        cg.setShouldSmoothFonts(false)
        cg.setShouldSubpixelPositionFonts(false)
    }

    func fill(_ path: CGPath, _ color: String) {
        cg.setFillColor(ink(color))
        cg.addPath(path)
        cg.fillPath()
    }

    func wash(_ path: CGPath, top: CGColor, bottom: CGColor) {
        let bounds = path.boundingBoxOfPath
        let gradient = CGGradient(colorsSpace: sRGB, colors: [top, bottom] as CFArray, locations: [0, 1])!
        cg.saveGState()
        cg.addPath(path)
        cg.clip()
        cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bounds.minY),
                              end: CGPoint(x: 0, y: bounds.maxY), options: [])
        cg.restoreGState()
    }

    func outline(_ path: CGPath, _ color: CGColor, _ width: CGFloat = 1) {
        cg.setStrokeColor(color)
        cg.setLineWidth(width)
        cg.addPath(path)
        cg.strokePath()
    }

    func image(_ image: CGImage, at bounds: CGRect) {
        cg.saveGState()
        cg.translateBy(x: bounds.minX, y: bounds.maxY)
        cg.scaleBy(x: 1, y: -1)
        cg.draw(image, in: rect(0, 0, bounds.width, bounds.height))
        cg.restoreGState()
    }

    func sprite(_ name: String, at bounds: CGRect) {
        image(artwork[name]!, at: bounds)
    }

    func texture(_ name: String, in path: CGPath, tileSize: CGSize, opacity: CGFloat = 1) {
        cg.saveGState()
        cg.addPath(path)
        cg.clip()
        cg.setAlpha(opacity)
        let bounds = path.boundingBoxOfPath
        let left = floor(bounds.minX / tileSize.width) * tileSize.width
        let top = floor(bounds.minY / tileSize.height) * tileSize.height
        for y in stride(from: top, to: bounds.maxY, by: tileSize.height) {
            for x in stride(from: left, to: bounds.maxX, by: tileSize.width) {
                sprite(name, at: rect(x, y, tileSize.width, tileSize.height))
            }
        }
        cg.restoreGState()
    }

    func clay(_ path: CGPath, recessed: Bool = false) {
        let tile = CGSize(width: 320, height: 324)
        fill(path, "graphite")
        texture("graphite", in: path, tileSize: tile)
        wash(path, top: ink("#F3E9D2").copy(alpha: recessed ? 0.02 : 0.07)!,
             bottom: ink("#100D0B").copy(alpha: recessed ? 0.38 : 0.17)!)
        outline(path, ink(recessed ? "#1C1916" : "#51463D").copy(alpha: 0.8)!)
    }

    func studio(_ bounds: CGRect) {
        let backdrop = CGPath(rect: bounds, transform: nil)
        fill(backdrop, "#E2C3AB")
        texture("vanilla", in: backdrop, tileSize: CGSize(width: 138, height: 45), opacity: 0.4)
        wash(backdrop, top: ink("#FBDBBD").copy(alpha: 0.4)!,
             bottom: ink("#A56B48").copy(alpha: 0.2)!)
    }

    func label(_ runs: [(String, String)], x: CGFloat, y: CGFloat, size: CGFloat,
               terminal: Bool = false, weight: NSFont.Weight = .medium,
               align: NSTextAlignment = .left) {
        let font: CTFont
        if terminal {
            font = CTFontCreateWithGraphicsFont(mono, size, nil, nil)
        } else {
            let system = NSFont.systemFont(ofSize: size, weight: weight)
            let descriptor = system.fontDescriptor.withDesign(.rounded) ?? system.fontDescriptor
            font = CTFontCreateWithFontDescriptor(descriptor as CTFontDescriptor, size, nil)
        }
        let text = NSMutableAttributedString()
        for (string, color) in runs {
            text.append(NSAttributedString(string: string, attributes: [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): ink(color),
                .init(kCTLigatureAttributeName as String): 0
            ]))
        }
        let line = CTLineCreateWithAttributedString(text)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        let offset = align == .center ? width / 2 : align == .right ? width : 0
        cg.saveGState()
        cg.translateBy(x: x - offset, y: y)
        cg.scaleBy(x: 1, y: -1)
        cg.textMatrix = .identity
        cg.textPosition = .zero
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    func text(_ string: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 16,
              color: String = "vanilla", terminal: Bool = false,
              weight: NSFont.Weight = .medium, align: NSTextAlignment = .left) {
        label([(string, color)], x: x, y: y, size: size, terminal: terminal, weight: weight, align: align)
    }

    func line(_ points: [(CGFloat, CGFloat)], color: String = "vanilla", width: CGFloat = 2) {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        outline(path, ink(color), width)
    }

    func bead(_ x: CGFloat, _ y: CGFloat, color: String, size: CGFloat = 11) {
        let shape = CGPath(ellipseIn: rect(x, y, size, size), transform: nil)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0.5, height: -1.5), blur: 2, color: ink("#120C08").copy(alpha: 0.7))
        fill(shape, color)
        cg.restoreGState()
        wash(shape, top: ink("#FFF3D6").copy(alpha: 0.25)!, bottom: ink("#190D05").copy(alpha: 0.28)!)
    }

    func tab(_ title: String, _ bounds: CGRect, _ state: TabState) {
        let shape = rounded(state == .pressed ? bounds.insetBy(dx: 0, dy: 1.5) : bounds, 12)
        let selected = state == .selected || state == .pressed
        let textColor: String
        cg.saveGState()
        if state != .pressed {
            cg.setShadow(offset: CGSize(width: 1, height: -2), blur: 2, color: ink("#120C08").copy(alpha: 0.72))
        }
        fill(shape, selected ? "persimmon" : "graphite")
        cg.restoreGState()
        if selected {
            texture("persimmon", in: shape, tileSize: CGSize(width: 42, height: 46))
            wash(shape, top: ink("#FFE0AA").copy(alpha: state == .pressed ? 0.02 : 0.26)!,
                 bottom: ink("#522415").copy(alpha: state == .pressed ? 0.19 : 0.13)!)
            outline(shape, ink("#C14C22"))
            textColor = "ink"
        } else {
            clay(shape, recessed: state == .rest || state == .disabled)
            textColor = state == .disabled ? "muted" : "vanilla"
        }
        if state == .hover {
            outline(shape, ink("#807166"))
        }
        if state == .focused {
            outline(rounded(bounds.insetBy(dx: -3, dy: -3), 15), ink("butter"), 2)
        }
        text(title, bounds.midX, bounds.midY + 5.5, size: 15, color: textColor, weight: .semibold, align: .center)
    }

    func status(_ status: AgentStatus, x: CGFloat, y: CGFloat, terminal: Bool = false) {
        let color = status.color
        if status == .idle || status == .unknown {
            let circle = CGPath(ellipseIn: rect(x - 5, y - 5, 10, 10), transform: nil)
            if status == .unknown {
                outline(circle, ink(color), 1.5)
            } else {
                fill(circle, color)
            }
        } else {
            status.path(x: x, y: y, draw: self)
        }
        text(status.rawValue, x + 12, y + 5, size: terminal ? 16 : 14,
             color: terminal ? color : "vanilla", terminal: terminal)
    }

    func screen(_ bounds: CGRect, contents: () -> Void) {
        let well = rounded(bounds, 8)
        outline(well, ink("#171411"), 2)
        fill(well, "screen")
        cg.saveGState()
        cg.clip(to: bounds.insetBy(dx: 10, dy: 8))
        contents()
        cg.restoreGState()
    }

    func save(_ name: String) throws {
        let file = kit.appending(path: "previews/\(name).png")
        guard let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil),
              let result = cg.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(output, result, nil)
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    }
}

enum TabState { case selected, rest, hover, pressed, focused, disabled }

enum AgentStatus: String, CaseIterable {
    case working = "Working…", waiting = "Needs input", ready = "Ready"
    case failed = "Failed", idle = "Idle", unknown = "Unknown"

    var color: String {
        switch self {
        case .working: "persimmon"
        case .waiting: "butter"
        case .ready: "pistachio"
        case .failed: "watermelon"
        case .idle, .unknown: "muted"
        }
    }

    func path(x: CGFloat, y: CGFloat, draw: Canvas) {
        switch self {
        case .working: draw.line([(x-5,y), (x-2,y), (x,y-4), (x+2,y+4), (x+4,y), (x+6,y)], color: color, width: 1.7)
        case .waiting: draw.line([(x,y-5), (x,y+1)], color: color); draw.line([(x,y+5), (x+0.1,y+5)], color: color)
        case .ready: draw.line([(x-5,y), (x-1,y+4), (x+5,y-4)], color: color)
        case .failed: draw.line([(x-4,y-4), (x+4,y+4)], color: color); draw.line([(x+4,y-4), (x-4,y+4)], color: color)
        case .idle, .unknown: break
        }
    }
}

func silhouette() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 29, y: 13))
    path.addCurve(to: CGPoint(x: 1250, y: 12), control1: CGPoint(x: 370, y: 10), control2: CGPoint(x: 970, y: 13))
    path.addQuadCurve(to: CGPoint(x: 1269, y: 34), control: CGPoint(x: 1267, y: 12))
    path.addCurve(to: CGPoint(x: 1270, y: 763), control1: CGPoint(x: 1271, y: 240), control2: CGPoint(x: 1268, y: 551))
    path.addQuadCurve(to: CGPoint(x: 1247, y: 783), control: CGPoint(x: 1269, y: 786))
    path.addCurve(to: CGPoint(x: 32, y: 783), control1: CGPoint(x: 890, y: 780), control2: CGPoint(x: 324, y: 786))
    path.addQuadCurve(to: CGPoint(x: 10, y: 762), control: CGPoint(x: 10, y: 785))
    path.addCurve(to: CGPoint(x: 11, y: 32), control1: CGPoint(x: 9, y: 514), control2: CGPoint(x: 11, y: 295))
    path.addQuadCurve(to: CGPoint(x: 29, y: 13), control: CGPoint(x: 11, y: 13))
    path.closeSubpath()
    return path
}

func workspace(_ draw: Canvas) {
    draw.studio(rect(0, 0, 1280, 800))
    let body = silhouette()
    draw.cg.saveGState()
    draw.cg.setShadow(offset: CGSize(width: 1, height: -5), blur: 10, color: ink("#3C211B").copy(alpha: 0.5))
    draw.fill(body, "graphite")
    draw.cg.restoreGState()
    draw.clay(body)
    draw.outline(rounded(rect(17, 18, 1246, 48), 13), ink("#211C18").copy(alpha: 0.75)!)
    for (x, color) in [(31.0, "watermelon"), (57.0, "butter"), (83.0, "pistachio")] {
        draw.bead(x, 34, color: color, size: 15)
    }
    draw.sprite("wordmark", at: rect(116, 28, 91, 27))
    draw.tab("main", rect(226, 23, 100, 36), .selected)
    draw.tab("renderer", rect(336, 23, 129, 36), .rest)
    draw.sprite("control-add", at: rect(475, 27, 27, 29))
    draw.sprite("control-split", at: rect(1166, 25, 36, 31))
    draw.sprite("control-settings", at: rect(1214, 24, 34, 33))

    draw.clay(rounded(rect(19, 70, 199, 703), 8), recessed: true)
    draw.text("Projects", 34, 102, size: 16, weight: .semibold)
    let projects = [("smoosh", "persimmon", 134.0), ("website", "pistachio", 284.0), ("dotfiles", "lavender", 322.0)]
    for (name, color, y) in projects {
        let triangle: [(CGFloat, CGFloat)] = name == "smoosh"
            ? [(35,y-5), (40,y), (45,y-5)] : [(38,y-7), (43,y-2), (38,y+3)]
        draw.line(triangle, width: 1.8)
        draw.sprite("folder-\(color)", at: rect(51, y - 16, 29, 25))
        draw.text(name, 86, y + 3, size: 16, weight: .semibold)
    }
    let selection = rounded(rect(46, 151, 158, 32), 7)
    draw.fill(selection, "#25211F")
    draw.outline(selection, ink("#4B4038"))
    for (name, color, y) in [("main", "persimmon", 166.0), ("renderer", "vanilla", 199.0), ("agents", "butter", 233.0)] {
        draw.bead(59, y - 6, color: color, size: 9)
        draw.text(name, 78, y + 5, size: 15)
    }
    draw.sprite("mochi-peek-reference", at: rect(25, 719, 87, 54))

    draw.screen(rect(228, 70, 604, 703)) { editor(draw) }
    draw.screen(rect(843, 70, 417, 331)) { agent(draw) }
    draw.screen(rect(843, 412, 417, 361)) { shell(draw) }
}

func editor(_ draw: Canvas) {
    let code: [[(String, String)]] = [
        [("import", "lavender"), (" SwiftUI", "vanilla")],
        [],
        [("struct", "lavender"), (" PaneView", "powder-blue"), (": View {", "vanilla")],
        [("    let", "lavender"), (" title: ", "vanilla"), ("String", "butter")],
        [],
        [("    @State", "pistachio"), (" private var", "lavender"), (" isActive = ", "vanilla"), ("false", "powder-blue")],
        [],
        [("    var", "lavender"), (" body: ", "vanilla"), ("some", "lavender"), (" View ", "butter"), ("{", "vanilla")],
        [("        VStack", "butter"), ("(alignment: ", "vanilla"), (".leading", "powder-blue"), (", spacing: 8) {", "vanilla")],
        [("            HStack", "butter"), (" {", "vanilla")],
        [("                Text", "butter"), ("(title)", "vanilla")],
        [("                Spacer", "butter"), ("()", "vanilla")],
        [("                Circle", "butter"), ("()", "vanilla")],
        [("                    .fill", "powder-blue"), ("(isActive ? ", "vanilla"), (".orange", "powder-blue"), (" : ", "vanilla"), (".gray", "powder-blue"), (")", "vanilla")],
        [("                    .frame", "powder-blue"), ("(width: 8, height: 8)", "vanilla")],
        [("            }", "vanilla")],
        [],
        [("            .padding", "powder-blue"), ("(12)", "vanilla")],
        [],
        [("            .onTapGesture", "powder-blue"), (" {", "vanilla")],
        [("                isActive", "vanilla"), (".toggle", "powder-blue"), ("()", "vanilla")],
        [("            }", "vanilla")],
        [("        }", "vanilla")],
        [("    }", "vanilla")],
        [("}", "vanilla")],
        [("~", "muted")]
    ]
    for (index, row) in code.enumerated() {
        let baseline = terminalBaseline(index, startingAt: 101)
        draw.text("\(index + 1)", 267, baseline, size: 16, color: "muted", terminal: true, align: .right)
        draw.label(row, x: 290, y: baseline, size: 16, terminal: true)
    }
    draw.fill(rounded(rect(239, 731, 582, 33), 5), "#2A2521")
    draw.fill(rounded(rect(246, 737, 72, 22), 4), "persimmon")
    draw.text("NORMAL", 282, 753, size: 13, color: "ink", terminal: true, align: .center)
    draw.text("PaneView.swift", 330, 753, size: 14, terminal: true)
    draw.text("12:8", 808, 753, size: 14, terminal: true, align: .right)
}

func agent(_ draw: Canvas) {
    let firstBaseline: CGFloat = 102
    let rows: [[(String, String)]] = [
        [("● ", "persimmon"), ("✳ Codex", "vanilla")],
        [],
        [("> Refine pane spacing", "vanilla")],
        [],
        [("• Read PaneView.swift", "vanilla")],
        [("• Edited PaneView.swift", "vanilla")],
        [("+  .padding(12)", "pistachio")],
        [("−  .padding(8)", "watermelon")],
        []
    ]
    for (index, row) in rows.enumerated() {
        draw.label(row, x: 861, y: terminalBaseline(index, startingAt: firstBaseline), size: 16, terminal: true)
    }
    let workingBaseline = terminalBaseline(rows.count, startingAt: firstBaseline)
    draw.status(.working, x: 867, y: workingBaseline - 5, terminal: true)
}

func shell(_ draw: Canvas) {
    let textX: CGFloat = 861
    let firstBaseline: CGFloat = 444
    let rows: [[(String, String)]] = [
        [("❯ ", "pistachio"), ("git status", "vanilla")],
        [("On branch main", "vanilla")],
        [("Changes not staged for commit:", "vanilla")],
        [("  modified:  PaneView.swift", "watermelon")],
        [],
        [("❯", "pistachio")]
    ]
    for (index, row) in rows.enumerated() {
        draw.label(row, x: textX, y: terminalBaseline(index, startingAt: firstBaseline), size: 16, terminal: true)
    }
    let promptBaseline = terminalBaseline(rows.count - 1, startingAt: firstBaseline)
    draw.cg.setFillColor(ink("persimmon"))
    draw.cg.fill(rect(textX + 2 * terminalCellWidth, promptBaseline - 14, terminalCellWidth, 18))
}

func specimens(_ draw: Canvas) {
    draw.studio(rect(0, 0, 960, 600))
    draw.clay(rounded(rect(14, 14, 932, 572), 22))
    draw.text("Handcrafted", 40, 62, size: 28, weight: .semibold)
    draw.text("Control states", 41, 106, size: 17, weight: .semibold)
    let tabs: [(String, TabState)] = [("Rest", .rest), ("Hover", .hover), ("Pressed", .pressed),
                                     ("Focused", .focused), ("Selected", .selected), ("Disabled", .disabled)]
    for (i, tab) in tabs.enumerated() {
        draw.tab(tab.0, rect(40 + CGFloat(i) * 146, 122, 128, 36), tab.1)
    }
    draw.text("Agent states", 41, 203, size: 17, weight: .semibold)
    for (i, state) in AgentStatus.allCases.enumerated() {
        draw.status(state, x: 48 + CGFloat(i) * 146, y: 231)
    }
    draw.line([(40,264), (920,264)], color: "#64594D", width: 1)
    draw.text("Material samples", 41, 311, size: 17, weight: .semibold)
    let materials = [("Graphite furniture", "graphite", 320.0, 324.0),
                     ("Persimmon tab", "persimmon", 42.0, 46.0),
                     ("Vanilla clay", "vanilla", 138.0, 45.0),
                     ("Flat terminal screen", "screen", 0.0, 0.0)]
    for (i, material) in materials.enumerated() {
        let x = 40 + CGFloat(i) * 220
        let sample = rounded(rect(x, 329, 200, 136), 10)
        draw.fill(sample, material.1)
        if material.1 != "screen" {
            draw.texture(material.1, in: sample, tileSize: CGSize(width: material.2, height: material.3))
        }
        draw.outline(sample, ink("#78685B"))
        draw.text(material.0, x, 494, size: 14, weight: .semibold)
    }
    draw.sprite("folder-persimmon", at: rect(41, 518, 34, 28))
    draw.sprite("folder-pistachio", at: rect(85, 518, 34, 28))
    draw.sprite("folder-lavender", at: rect(129, 518, 34, 28))
    draw.sprite("wordmark", at: rect(805, 512, 112, 33))
}

func expressions(_ draw: Canvas) {
    draw.studio(rect(0, 0, 960, 460))
    draw.clay(rounded(rect(14, 14, 932, 432), 22))
    draw.text("Mochi", 40, 58, size: 26, weight: .semibold)
    let poses = [("Peeking", "peek"), ("Success", "nod"), ("Failure", "glance"),
                 ("Dozing", "doze"), ("Needs input", "point"), ("Rare discovery", "mini")]
    for (i, pose) in poses.enumerated() {
        let x = 40 + CGFloat(i % 3) * 298
        let y = 81 + CGFloat(i / 3) * 174
        draw.clay(rounded(rect(x, y, 284, 155), 12), recessed: true)
        draw.sprite("mochi-\(pose.1)", at: rect(x + 54, y + 7, 176, 112))
        draw.text(pose.0, x + 142, y + 138, size: 14, weight: .semibold, align: .center)
    }
}

let artworkFolder = kit.appending(path: "artwork", directoryHint: .isDirectory)
let files = try FileManager.default.contentsOfDirectory(at: artworkFolder, includingPropertiesForKeys: nil)
let images = try Dictionary(uniqueKeysWithValues: files.filter { $0.pathExtension == "png" }.map {
    ($0.deletingPathExtension().lastPathComponent, try bitmap($0))
})

for scale in 1...2 {
    let draw = try Canvas(size: CGSize(width: 1280, height: 800), scale: scale, artwork: images)
    workspace(draw)
    try draw.save("workspace@\(scale)x")
}
let controlSheet = try Canvas(size: CGSize(width: 960, height: 600), scale: 1, artwork: images)
specimens(controlSheet)
try controlSheet.save("controls-and-materials")
let mochiSheet = try Canvas(size: CGSize(width: 960, height: 460), scale: 1, artwork: images)
expressions(mochiSheet)
try mochiSheet.save("mochi-expressions")
