import AppKit
import SwiftUI

enum MeridianTheme {
    static let backdropColor = color(0x101215)
    static let accentColor = color(0xF0F3F6)
    static let backdrop = Color(nsColor: backdropColor)
    static let accent = Color(nsColor: accentColor)
    static let muted = Color(nsColor: color(0xB5BEC7))
    static let secondary = Color(nsColor: color(0x919DA8))

    @MainActor
    static let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    static func ambientImage(_ thumbnail: CGImage) -> CGImage? {
        guard let gray = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
              let context = CGContext(data: nil, width: thumbnail.width, height: thumbnail.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: gray,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: thumbnail.width, height: thumbnail.height))
        return context.makeImage()
    }

    private static func color(_ rgb: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 0xff) / 255,
                green: CGFloat((rgb >> 8) & 0xff) / 255,
                blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
    }
}
