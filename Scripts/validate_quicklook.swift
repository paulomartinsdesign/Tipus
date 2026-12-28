import Foundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Verify what Launch Services inferred. Never override the request's type.
guard CommandLine.arguments.count == 4 else {
    print("usage: thumbnail source expected-uti output.png|--registration-only")
    exit(2)
}
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let expected = CommandLine.arguments[2]
let values = try source.resourceValues(forKeys: [.contentTypeKey, .isPackageKey, .isDirectoryKey])
let detected = values.contentType?.identifier ?? "unknown"
print(source.lastPathComponent, "detected", detected, "package", values.isPackage == true)
guard detected == expected, let directory = values.isDirectory, (values.isPackage == true) == directory,
      values.contentType?.conforms(to: directory ? .package : .data) == true else {
    print("FAIL expected", expected, "with matching file/package semantics")
    exit(1)
}
if CommandLine.arguments[3] == "--registration-only" { exit(0) }

/// Exclude generic document icons. Expect a linear fill and a radial gradient.
let destination = URL(fileURLWithPath: CommandLine.arguments[3])
let request = QLThumbnailGenerator.Request(fileAt: source, size: CGSize(width: 256, height: 256),
                                            scale: 1, representationTypes: .thumbnail)
DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
    QLThumbnailGenerator.shared.cancel(request)
    print("FAIL timeout")
    exit(2)
}
QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, error in
    guard let representation, representation.type == .thumbnail else {
        print("FAIL", request.contentType as Any, error as Any)
        exit(1)
    }
    let image = representation.cgImage
    let size = 256, stride = 4 * size
    guard image.width == size, image.height == size,
          let bitmap = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: stride,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let out = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { print("FAIL wrong size or output URL"); exit(1) }
    CGImageDestinationAddImage(out, image, nil)
    guard CGImageDestinationFinalize(out) else { print("FAIL PNG"); exit(1) }
    bitmap.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    let pixels = bitmap.data!.assumingMemoryBound(to: UInt8.self)
    var red = [0, 0], blue = [0, 0]
    for y in 0..<size {
        for x in 0..<size {
            let i = y * stride + 4 * x
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            if r > max(g, b) + 35 { red[x / 128] += 1 }
            if b > max(r, g) + 35 { blue[x / 128] += 1 }
        }
    }
    guard (red + blue).allSatisfy({ $0 > 100 }) else { print("FAIL color counts", red, blue); exit(1) }
    print("pass Quick Look", source.lastPathComponent, "red", red, "blue", blue)
    exit(0)
}
dispatchMain()
