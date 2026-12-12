// Original mark for the community iPad build. Render before actool so the OS can
// generate sizes and masks. Source art is resolution independent, fully opaque and sRGB.
import CoreGraphics
import Foundation
import ImageIO

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let canvas = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                       space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let origin = CGPoint(x: 0, y: 1024)
let end = CGPoint(x: 910, y: 0)
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [r / 255, g / 255, b / 255, a])!
}
func fill(_ colors: [CGColor], _ points: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: points)!
}
let gradient = fill([color(96, 194, 255), color(46, 112, 255), color(32, 67, 233), color(33, 45, 199)],
                    [0, 0.44, 0.80, 1])
canvas.drawLinearGradient(gradient, start: origin, end: end,
                          options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])

// One open pair of brackets and a slightly tilted insertion stroke.
canvas.setLineCap(.round)
canvas.setLineJoin(.round)
canvas.setStrokeColor(color(252, 254, 255))
canvas.setLineWidth(86)
canvas.setShadow(offset: CGSize(width: 0, height: -13), blur: 24, color: color(15, 42, 150, 0.26))
func stroke(_ points: [CGPoint]) {
    canvas.addLines(between: points)
    canvas.strokePath()
}
stroke([CGPoint(x: 322, y: 674), CGPoint(x: 161, y: 512), CGPoint(x: 322, y: 350)])
stroke([CGPoint(x: 702, y: 674), CGPoint(x: 863, y: 512), CGPoint(x: 702, y: 350)])
canvas.setLineWidth(78)
stroke([CGPoint(x: 584, y: 762), CGPoint(x: 440, y: 262)])

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let file = CGImageDestinationCreateWithURL(output as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(file, canvas.makeImage()!, nil)
guard CGImageDestinationFinalize(file) else { exit(1) }
