// Rebuild the Tipus icon from the adjacent SVG using macOS frameworks.
// swift Support/make-icon.swift build/AppIcon.iconset
// iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
import AppKit

let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("AppIcon.svg")
let artwork = try Data(contentsOf: source)
let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

// The SVG uses a 1024-unit canvas. Enlarge the tile and the T independently
// at small sizes, keeping the T's optical center fixed within the tile.
func image(at pixels: Int) throws -> NSImage {
    let svg = try XMLDocument(data: artwork)
    if pixels <= 64 {
        let tileWidth: Double = pixels == 16 ? 896 : (pixels == 32 ? 864 : 832)
        let letterHeight: Double = pixels <= 32 ? 624 : 612
        guard let tile = svg.rootElement()?.elements(forName: "g").first,
              let letter = tile.elements(forName: "g").first,
              let tileTransform = tile.attribute(forName: "transform"),
              let letterTransform = letter.attribute(forName: "transform") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        tileTransform.stringValue = "translate(512 512) scale(\(tileWidth / 824)) translate(-512 -512)"
        let original = letterTransform.stringValue ?? ""
        letterTransform.stringValue = "translate(516 532) scale(\(letterHeight / 602)) translate(-516 -532) " + original
    }
    guard let image = NSImage(data: svg.xmlData), image.isValid else { throw CocoaError(.fileReadCorruptFile) }
    return image
}

func render(_ image: NSImage, pixels: Int) throws -> NSBitmapImageRep {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    image.draw(in: NSRect(origin: .zero, size: bitmap.size), from: .zero, operation: .copy, fraction: 1)
    context.flushGraphics()
    return bitmap
}

func png(at pixels: Int) throws -> Data {
    let vector = try image(at: pixels)
    let scale = pixels <= 64 ? 6 : (pixels <= 256 ? 2 : 1)
    let raster = try render(vector, pixels: pixels * scale)
    let final: NSBitmapImageRep
    if scale == 1 {
        final = raster
    } else {
        guard let image = raster.cgImage else { throw CocoaError(.fileWriteUnknown) }
        final = try render(NSImage(cgImage: image, size: raster.size), pixels: pixels)
    }
    guard let bytes = final.retagging(with: .sRGB)?.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return bytes
}

var images = [Int: Data]()
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = base * scale
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(base)x\(base)\(suffix).png"
        let data = try images[size] ?? png(at: size)
        images[size] = data
        try data.write(to: out.appendingPathComponent(name), options: .atomic)
    }
}
print("✓ \(out.path)")
