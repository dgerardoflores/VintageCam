import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// Compile together with the app's rendering sources. No photos are uploaded.
guard CommandLine.arguments.count == 4,
      let style = PhotoStyle(rawValue: CommandLine.arguments[3]) else {
    fatalError("input output-directory style-id")
}
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let profile = try PhotoFilter.analyze(data)
func save(_ name: String, _ recipe: EditRecipe, _ profile: AdaptiveProfile) throws {
    let image = try PhotoFilter.preview(data, recipe: recipe, maxPixelSize: 1400, profile: profile)
    let url = output.appendingPathComponent(name + ".png")
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fatalError("Cannot create PNG") }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("Cannot write PNG") }
}
try save("original", EditRecipe(intensity: 0), .fixed)
try save("fixed", EditRecipe(style: style), .fixed)
try save("adaptive", EditRecipe(style: style), profile)
