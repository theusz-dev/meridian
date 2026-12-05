import CoreGraphics

enum CropRatio: String, CaseIterable, Identifiable {
    case free = "Livre"
    case square = "1:1"
    case fourThree = "4:3"
    case threeFour = "3:4"
    case sixteenNine = "16:9"

    var id: Self { self }

    var sides: CGSize? {
        switch self {
        case .free: nil
        case .square: CGSize(width: 1, height: 1)
        case .fourThree: CGSize(width: 4, height: 3)
        case .threeFour: CGSize(width: 3, height: 4)
        case .sixteenNine: CGSize(width: 16, height: 9)
        }
    }

    var aspect: CGFloat? { sides.map { $0.width / $0.height } }
}

enum CropGeometry {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    static let initial = full.insetBy(dx: 0.08, dy: 0.08)

    static func pixelRect(_ rect: CGRect, size: CGSize, ratio: CropRatio = .free) -> CGRect {
        let clipped = rect.intersection(full)
        guard !clipped.isNull, !clipped.isEmpty else { return .zero }
        let scaled = CGRect(x: clipped.minX * size.width, y: clipped.minY * size.height,
                            width: clipped.width * size.width, height: clipped.height * size.height)
        // Avoid rounding a preset fraction that falls within floating-point noise of a pixel boundary.
        let left = floor(scaled.minX + 1e-7)
        let top = floor(scaled.minY + 1e-7)
        let right = ceil(scaled.maxX - 1e-7)
        let bottom = ceil(scaled.maxY - 1e-7)
        guard let sides = ratio.sides else {
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
        let maxUnits = floor(min(size.width / sides.width, size.height / sides.height))
        guard maxUnits > 0 else {
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
        let units = min(maxUnits, max(1, (min(scaled.width / sides.width, scaled.height / sides.height)).rounded()))
        let width = units * sides.width
        let height = units * sides.height
        return CGRect(x: min(max(0, (scaled.midX - width / 2).rounded()), size.width - width),
                      y: min(max(0, (scaled.midY - height / 2).rounded()), size.height - height),
                      width: width, height: height)
    }

    static func fitting(_ rect: CGRect, ratio: CGFloat) -> CGRect {
        let width = min(rect.width, rect.height * ratio)
        let height = width / ratio
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    static func moved(_ rect: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
        CGRect(x: min(max(0, rect.minX + dx), 1 - rect.width),
               y: min(max(0, rect.minY + dy), 1 - rect.height), width: rect.width, height: rect.height)
    }

    static func between(anchor: CGPoint, pointer: CGPoint, ratio: CGFloat?, direction: CGPoint? = nil) -> CGRect {
        let signX: CGFloat = (direction?.x ?? (pointer.x - anchor.x)) >= 0 ? 1 : -1
        let signY: CGFloat = (direction?.y ?? (pointer.y - anchor.y)) >= 0 ? 1 : -1
        let limitX = signX > 0 ? 1 - anchor.x : anchor.x
        let limitY = signY > 0 ? 1 - anchor.y : anchor.y
        var width = min(limitX, max(0.002, (pointer.x - anchor.x) * signX))
        var height = min(limitY, max(0.002, (pointer.y - anchor.y) * signY))
        if let ratio {
            width = min(max(width, height * ratio), limitX, limitY * ratio)
            height = width / ratio
        }
        return CGRect(x: anchor.x + (signX < 0 ? -width : 0), y: anchor.y + (signY < 0 ? -height : 0),
                      width: width, height: height)
    }
}
