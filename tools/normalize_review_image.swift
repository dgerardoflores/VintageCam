import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Normalize orientation and remove identifying metadata. Input must be SDR.
guard CommandLine.arguments.count == 4 else { fatalError("input output max-side") }
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let limit = Int(CommandLine.arguments[3]) ?? 0
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int else {
    fatalError("Cannot read image")
}
let side = limit > 0 ? min(limit, max(width, height)) : max(width, height)
let options: [CFString: Any] = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceThumbnailMaxPixelSize: side,
    kCGImageSourceShouldCacheImmediately: true
]
guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(data: nil, width: image.width, height: image.height,
                              bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("Cannot decode image")
}
context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
guard let normalized = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Cannot encode image")
}
CGImageDestinationAddImage(destination, normalized, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Cannot write image") }
print("\(image.width) \(image.height)")
