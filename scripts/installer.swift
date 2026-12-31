import AppKit

// Finder supplies the two draggable icons and their localized filenames.
let args = CommandLine.arguments
guard args.count == 5 else { throw CocoaError(.fileReadInvalidFileName) }
let folder = URL(fileURLWithPath: args[2], isDirectory: true)
let canvas = NSRect(x: 0, y: 0, width: 640, height: 440)
guard let sky = NSImage(contentsOfFile: args[1]), let bitmap = sky.representations.first,
      sky.size.width > 0, sky.size.height > 0, bitmap.pixelsWide >= 1280, bitmap.pixelsHigh >= 880 else {
    throw CocoaError(.fileReadCorruptFile)
}
let fill = max(canvas.width / sky.size.width, canvas.height / sky.size.height)
let crop = NSRect(x: (sky.size.width - canvas.width / fill) / 2,
                  y: (sky.size.height - canvas.height / fill) / 2,
                  width: canvas.width / fill, height: canvas.height / fill)
let ink = NSColor(srgbRed: 0.045, green: 0.18, blue: 0.17, alpha: 1)

func label(_ text: String, top: CGFloat, font: NSFont, opacity: CGFloat = 1) {
    let line = NSAttributedString(string: text, attributes: [
        .font: font, .foregroundColor: ink.withAlphaComponent(opacity)
    ])
    let size = line.size()
    line.draw(at: NSPoint(x: canvas.midX - size.width / 2, y: canvas.height - top - size.height))
}

for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width) * scale,
        pixelsHigh: Int(canvas.height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = canvas.size
    if let profile = NSColorSpace.sRGB.iccProfileData {
        rep.setProperty(.colorSyncProfileData, withValue: profile)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    sky.draw(in: canvas, from: crop, operation: .copy, fraction: 1)
    // Lift the clouds behind Finder labels and the footer.
    NSGradient(starting: .white.withAlphaComponent(0.35), ending: .white.withAlphaComponent(0.06))?
        .draw(in: canvas, angle: 90)
    let title = NSFont.systemFont(ofSize: 34, weight: .bold)
    let rounded = title.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 34) }
    label("Fommi", top: 25, font: rounded ?? title)
    label("Your Mac, within reach.", top: 69, font: .systemFont(ofSize: 14, weight: .medium), opacity: 0.78)
    label("将 Fommi 拖到「应用程序」文件夹", top: 109, font: .systemFont(ofSize: 15, weight: .semibold))
    label("Drag Fommi into Applications", top: 132, font: .systemFont(ofSize: 13), opacity: 0.84)

    // AppKit draws bottom-up. Align the arrow with the Finder icon centers.
    let y = canvas.height - 214
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 268, y: y))
    arrow.line(to: NSPoint(x: 372, y: y))
    arrow.move(to: NSPoint(x: 363, y: y + 7))
    arrow.line(to: NSPoint(x: 372, y: y))
    arrow.line(to: NSPoint(x: 363, y: y - 7))
    arrow.lineWidth = 2.2
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    ink.withAlphaComponent(0.68).setStroke()
    arrow.stroke()
    ink.withAlphaComponent(0.16).setFill()
    // Keep the footer clear even if Finder reserves 92 pt for the title, path and status bars.
    NSRect(x: 64, y: canvas.height - 304, width: 512, height: 1).fill(using: .sourceOver)
    label("Fommi \(args[3])    ·    macOS \(args[4])+", top: 320,
          font: .systemFont(ofSize: 11, weight: .medium), opacity: 0.78)
    NSGraphicsContext.restoreGraphicsState()
    let name = scale == 1 ? "window.tiff" : "window@2x.tiff"
    try rep.tiffRepresentation!.write(to: folder.appendingPathComponent(name), options: .atomic)
}
