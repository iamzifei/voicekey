// Export pixel data only, in sRGB. The Blender project path, render timing
// and any other scene metadata stay in the maintainer's working directory.
import CoreGraphics
import Foundation
import ImageIO

private func export(_ suffix: String, side: Int, crop: CGFloat) throws {
    let src = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/Art/Transmitter.png")
    let folder = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "Resources"
    let dst = URL(fileURLWithPath: folder + "/Transmitter" + suffix + ".png")
    guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
        let pixels = CGImageSourceCreateImageAtIndex(source, 0, nil),
        pixels.width == 1600, pixels.height == 1280,
        let ctx = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileReadCorruptFile) }
    ctx.interpolationQuality = .high
    // In the film's resting pose the device extends from (367,186) to
    // (1276,1164). Center it optically above its shadow. At Finder list
    // sizes we tighten the frame, keeping the very same geometry and light.
    let scale = CGFloat(side) / crop
    ctx.scaleBy(x: scale, y: scale)
    ctx.draw(pixels, in: CGRect(x: crop / 2 - 822, y: crop / 2 - 595, width: 1600, height: 1280))
    guard let image = ctx.makeImage(),
        let destination = CGImageDestinationCreateWithURL(dst as CFURL, "public.png" as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

try export("", side: 1500, crop: 1500)
try export("-small", side: 256, crop: 1320)
