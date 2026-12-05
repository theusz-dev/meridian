import AppKit
import ImageIO
import UniformTypeIdentifiers

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: 1)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func fill(_ path: CGPath, _ color: CGColor, in context: CGContext) {
    context.addPath(path)
    context.setFillColor(color)
    context.fillPath()
}

func gradient(_ path: CGPath, colors: [UInt32], from: CGPoint, to: CGPoint, in context: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let gradient = CGGradient(colorsSpace: space, colors: colors.map(color) as CFArray, locations: nil)!
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

func shape(_ points: [(CGFloat, CGFloat)]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
    path.closeSubpath()
    return path
}

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let tile = rounded(CGRect(x: 90, y: 90, width: 844, height: 844), 188)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -10), blur: 29, color: color(0x08080D).copy(alpha: 0.6))
fill(tile, color(0x24222C), in: context)
context.restoreGState()
gradient(tile, colors: [0x403345, 0x22212A, 0x171820], from: CGPoint(x: 180, y: 910),
         to: CGPoint(x: 825, y: 100), in: context)
context.addPath(tile)
context.setStrokeColor(color(0x8B728A).copy(alpha: 0.36)!)
context.setLineWidth(4)
context.strokePath()

context.saveGState()
context.translateBy(x: 469, y: 543)
context.rotate(by: 0.20)
let rear = rounded(CGRect(x: -252, y: -176, width: 504, height: 352), 48)
fill(rear, color(0x4C3E50), in: context)
context.addPath(rear)
context.setStrokeColor(color(0x866980))
context.setLineWidth(5)
context.strokePath()
context.restoreGState()

context.saveGState()
context.translateBy(x: 548, y: 482)
context.rotate(by: -0.14)
let front = rounded(CGRect(x: -266, y: -186, width: 532, height: 372), 48)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -16), blur: 30, color: color(0x0B0A0F).copy(alpha: 0.83))
fill(front, color(0xE3B695), in: context)
context.restoreGState()
gradient(front, colors: [0xF5D2A6, 0xB78476], from: CGPoint(x: 0, y: 190), to: CGPoint(x: 0, y: -190), in: context)
let frame = rounded(CGRect(x: -242, y: -162, width: 484, height: 324), 32)
context.addPath(frame)
context.clip()
gradient(frame, colors: [0x705267, 0xD89B75], from: CGPoint(x: 0, y: 165), to: CGPoint(x: 0, y: -125), in: context)
for (x, y, r, a) in [(-190.0, 128.0, 4.5, 0.85), (-118.0, 92.0, 3.0, 0.6), (-40.0, 140.0, 3.5, 0.7),
                      (20.0, 96.0, 2.5, 0.5), (210.0, 132.0, 3.0, 0.65), (-205.0, 52.0, 2.5, 0.45),
                      (205.0, 30.0, 2.5, 0.4), (-70.0, 48.0, 2.0, 0.4)] {
    fill(CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), transform: nil),
         color(0xFFF1DC).copy(alpha: a)!, in: context)
}
let starCenter = CGPoint(x: 112, y: 34)
context.saveGState()
context.setLineCap(.round)
context.setStrokeColor(color(0xFFE2BC).copy(alpha: 0.4)!)
context.setLineWidth(5)
context.setLineDash(phase: 0, lengths: [1, 16])
let path = CGMutablePath()
path.move(to: CGPoint(x: starCenter.x - 270, y: -200))
path.addQuadCurve(to: CGPoint(x: starCenter.x + 270, y: -200), control: CGPoint(x: starCenter.x, y: 268))
context.addPath(path)
context.strokePath()
context.setStrokeColor(color(0xFFE2BC).copy(alpha: 0.6)!)
context.setLineWidth(4)
context.setLineDash(phase: 0, lengths: [18, 14])
context.move(to: CGPoint(x: starCenter.x, y: 175))
context.addLine(to: CGPoint(x: starCenter.x, y: -175))
context.strokePath()
context.restoreGState()
let glow = CGGradient(colorsSpace: space, colors: [color(0xFFD9A0).copy(alpha: 0.95)!, color(0xF2A66E).copy(alpha: 0.35)!,
                                                    color(0xF2A66E).copy(alpha: 0)!] as CFArray,
                      locations: [0, 0.35, 1])!
context.drawRadialGradient(glow, startCenter: starCenter, startRadius: 0, endCenter: starCenter, endRadius: 135, options: [])
func sparkle(_ center: CGPoint, _ radius: CGFloat, _ waist: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let tips = [CGPoint(x: 0, y: radius), CGPoint(x: radius, y: 0), CGPoint(x: 0, y: -radius), CGPoint(x: -radius, y: 0)]
    path.move(to: CGPoint(x: center.x + tips[0].x, y: center.y + tips[0].y))
    for index in 0..<4 {
        let next = tips[(index + 1) % 4]
        let mid = CGPoint(x: (tips[index].x + next.x) * waist, y: (tips[index].y + next.y) * waist)
        path.addQuadCurve(to: CGPoint(x: center.x + next.x, y: center.y + next.y),
                          control: CGPoint(x: center.x + mid.x, y: center.y + mid.y))
    }
    path.closeSubpath()
    return path
}
fill(sparkle(starCenter, 68, 0.12), color(0xFFF6E6), in: context)
fill(CGPath(ellipseIn: CGRect(x: starCenter.x - 12, y: starCenter.y - 12, width: 24, height: 24), transform: nil),
     color(0xFFFFFF), in: context)
fill(shape([(-255, -171), (-255, -40), (-151, 60), (-52, -26), (15, 20), (136, -66),
            (187, -5), (255, -51), (255, -171)]), color(0x6D4D65), in: context)
fill(shape([(-255, -171), (-255, -102), (-142, -39), (-42, -111), (57, -39),
            (149, -67), (255, -42), (255, -171)]), color(0x4C3D59), in: context)
fill(shape([(-255, -171), (-255, -134), (-158, -114), (-23, -152), (80, -108),
            (173, -129), (255, -106), (255, -171)]), color(0x342B43), in: context)
context.restoreGState()

func section(_ type: String, data: Data) -> Data {
    var length = UInt32(8 + data.count).bigEndian
    var bytes = Data(type.utf8)
    withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
    bytes.append(data)
    return bytes
}

let master = context.makeImage()!
let variants: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256),
    ("ic09", 512), ("ic10", 1024), ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)
]
var representations: [Int: Data] = [:]
var contents = Data()
for (type, dimension) in variants {
    if representations[dimension] == nil {
        let raster = CGContext(data: nil, width: dimension, height: dimension, bitsPerComponent: 8, bytesPerRow: 0,
                               space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        raster.interpolationQuality = .high
        raster.draw(master, in: CGRect(x: 0, y: 0, width: dimension, height: dimension))
        let png = NSMutableData()
        let writer = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, raster.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(writer))
        representations[dimension] = png as Data
    }
    contents.append(section(type, data: representations[dimension]!))
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])
try section("icns", data: contents).write(to: output, options: .atomic)
if CommandLine.arguments.count > 2 {
    try representations[1024]!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
}
