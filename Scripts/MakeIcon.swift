import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(EXIT_FAILURE)
}

func section(_ type: String, data: Data) -> Data {
    var length = UInt32(8 + data.count).bigEndian
    var bytes = Data(type.utf8)
    withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
    bytes.append(data)
    return bytes
}

func png(_ master: CGImage, size: Int, space: CGColorSpace) -> Data {
    let result = NSMutableData()
    guard let raster = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let writer = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil) else {
        fail("Não foi possível criar a representação de \(size) px.")
    }

    raster.interpolationQuality = .high
    raster.draw(master, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let image = raster.makeImage() else {
        fail("Não foi possível redimensionar o ícone para \(size) px.")
    }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer) else {
        fail("Não foi possível gravar a representação de \(size) px.")
    }
    return result as Data
}

let arguments = CommandLine.arguments
guard arguments.count == 3 || arguments.count == 4 else {
    fail("Uso: MakeIcon.swift <original.png> <saída.icns> [saída-1024.png]")
}

let input = URL(fileURLWithPath: arguments[1])
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      CGImageSourceGetType(source) == UTType.png.identifier as CFString,
      let master = CGImageSourceCreateImageAtIndex(source, 0, nil),
      master.width == master.height else {
    fail("O original do ícone deve ser um PNG quadrado legível.")
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let variants: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256),
    ("ic09", 512), ("ic10", 1024), ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)
]
var representations: [Int: Data] = [:]
var contents = Data()
for (type, size) in variants {
    let representation = representations[size] ?? png(master, size: size, space: space)
    representations[size] = representation
    contents.append(section(type, data: representation))
}

let output = URL(fileURLWithPath: arguments[2])
try section("icns", data: contents).write(to: output, options: .atomic)
if arguments.count == 4, let preview = representations[1024] {
    try preview.write(to: URL(fileURLWithPath: arguments[3]), options: .atomic)
}
