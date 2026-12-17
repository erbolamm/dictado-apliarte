import AppKit

func generateIcon() {
    let size = NSSize(width: 1024, height: 1024)
    let image = NSImage(size: size)
    image.lockFocus()

    guard let ctx = NSGraphicsContext.current?.cgContext else { return }

    // 1. Fondo squircle redondeado (estilo macOS)
    let rect = NSRect(x: 80, y: 80, width: 864, height: 864)
    let path = NSBezierPath(roundedRect: rect, xRadius: 195, yRadius: 195)

    // Sombra sutil exterior
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 40, color: NSColor(white: 0, alpha: 0.4).cgColor)
    NSColor.black.setFill()
    path.fill()
    ctx.restoreGState()

    // Gradiente de fondo (azul noche profundo a violeta oscuro elegante)
    ctx.saveGState()
    path.addClip()
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        NSColor(red: 0.08, green: 0.09, blue: 0.16, alpha: 1.0).cgColor, // #141729
        NSColor(red: 0.12, green: 0.14, blue: 0.28, alpha: 1.0).cgColor, // #1E2347
        NSColor(red: 0.06, green: 0.07, blue: 0.12, alpha: 1.0).cgColor  // #0F121F
    ] as CFArray
    let locations: [CGFloat] = [0.0, 0.5, 1.0]
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 944), end: CGPoint(x: 512, y: 80), options: [])
    }

    // Borde brillante sutil
    let strokePath = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 193, yRadius: 193)
    NSColor(white: 1.0, alpha: 0.15).setStroke()
    strokePath.lineWidth = 4
    strokePath.stroke()

    // 2. Ondas acústicas circulares concéntricas de fondo (cian brillante con desvanecimiento)
    let center = CGPoint(x: 512, y: 512)
    let waveColors: [(CGFloat, CGFloat)] = [(240, 0.08), (300, 0.05), (360, 0.03)]
    for (radius, alpha) in waveColors {
        ctx.saveGState()
        let wavePath = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        NSColor(red: 0.22, green: 0.74, blue: 0.97, alpha: alpha).setStroke() // Cyan #38BDF8
        wavePath.lineWidth = 6
        wavePath.stroke()
        ctx.restoreGState()
    }

    // 3. Símbolo del Micrófono (SF Symbol o silueta geométrica limpia)
    if let micSymbol = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil) {
        let config = NSImage.SymbolConfiguration(pointSize: 340, weight: .bold)
        if let configured = micSymbol.withSymbolConfiguration(config) {
            let symbolRect = NSRect(x: 337, y: 337, width: 350, height: 350)
            
            // Sombra con resplandor cyan/azul
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 30, color: NSColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.5).cgColor)
            NSColor(red: 0.94, green: 0.96, blue: 1.0, alpha: 1.0).set()
            configured.draw(in: symbolRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            ctx.restoreGState()
        }
    }

    // 4. Punto verde indicador de centinela activo en la parte superior derecha del icono
    let badgeCenter = CGPoint(x: 740, y: 740)
    let badgeRadius: CGFloat = 36
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 20, color: NSColor.systemGreen.cgColor)
    let badgePath = NSBezierPath(ovalIn: NSRect(x: badgeCenter.x - badgeRadius, y: badgeCenter.y - badgeRadius, width: badgeRadius * 2, height: badgeRadius * 2))
    NSColor.systemGreen.setFill()
    badgePath.fill()
    NSColor(white: 1.0, alpha: 0.8).setStroke()
    badgePath.lineWidth = 4
    badgePath.stroke()
    ctx.restoreGState()

    ctx.restoreGState()
    image.unlockFocus()

    // Exportar tamaños a la carpeta iconset
    let fileManager = FileManager.default
    let iconsetDir = URL(fileURLWithPath: "AppIcon.iconset")
    try? fileManager.removeItem(at: iconsetDir)
    try? fileManager.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

    let sizes: [(String, Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024)
    ]

    for (filename, px) in sizes {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: NSRect(x: 0, y: 0, width: 1024, height: 1024), operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        if let pngData = rep.representation(using: .png, properties: [:]) {
            let fileURL = iconsetDir.appendingPathComponent(filename)
            try? pngData.write(to: fileURL)
        }
    }

    print("Iconset generado en AppIcon.iconset")
}

generateIcon()
