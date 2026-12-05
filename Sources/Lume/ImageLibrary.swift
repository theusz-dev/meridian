import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

struct ImageEntry: Identifiable, Hashable, Sendable {
    let url: URL
    let modified: Date?
    let bytes: Int?
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var cacheKey: String { "\(url.absoluteString)|\(modified?.timeIntervalSinceReferenceDate ?? 0)|\(bytes ?? 0)" }
}

struct FolderContents: Sendable {
    let folder: URL
    let images: [ImageEntry]
    let selection: URL?
}

struct ImagePreview: Sendable {
    let image: CGImage
    let pixels: CGSize
    let format: String
}

enum CopyFormat: String, CaseIterable {
    case png = "PNG"
    case jpeg = "JPEG"

    var type: UTType { self == .png ? .png : .jpeg }
}

enum LibraryError: LocalizedError {
    case unsupported, exportFailed, originalDestination

    var errorDescription: String? {
        switch self {
        case .unsupported: "Não foi possível ler esta imagem."
        case .exportFailed: "Não foi possível salvar a cópia."
        case .originalDestination: "Escolha outro nome para preservar a imagem original."
        }
    }
}

enum ImageLibrary {
    private static let types = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        .compactMap { UTType($0) }.filter { $0.conforms(to: .image) }
    private static let commonExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "png", "gif", "tif", "tiff", "heic", "heif", "webp", "avif",
        "bmp", "ico", "icns", "jp2", "jxl", "dng"
    ]
    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
                                                    .contentModificationDateKey, .fileSizeKey]
    private static let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary

    static func accepts(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if commonExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return types.contains { type.conforms(to: $0) }
    }

    static func read(_ url: URL) throws -> FolderContents {
        let input = url.standardizedFileURL
        let isDirectory = try input.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        let folder = isDirectory ? input : input.deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        )
        var images: [ImageEntry] = []
        for file in files where accepts(file) {
            guard let values = try? file.resourceValues(forKeys: keys),
                  values.isRegularFile == true || values.isSymbolicLink == true,
                  values.isDirectory != true else { continue }
            if values.isSymbolicLink == true,
               (try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true {
                continue
            }
            images.append(entry(file, values: values))
        }
        if !isDirectory && !images.contains(where: { $0.url == input }) {
            guard let source = CGImageSourceCreateWithURL(input as CFURL, sourceOptions),
                  CGImageSourceGetCount(source) > 0 else { throw LibraryError.unsupported }
            images.append(entry(input, values: try input.resourceValues(forKeys: keys)))
        }
        images.sort { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.name < rhs.name : order == .orderedAscending
        }
        return FolderContents(folder: folder, images: images, selection: isDirectory ? nil : input)
    }

    private static func entry(_ url: URL, values: URLResourceValues) -> ImageEntry {
        ImageEntry(url: url.standardizedFileURL, modified: values.contentModificationDate, bytes: values.fileSize)
    }

    static func preview(_ entry: ImageEntry, maxPixel: Int) -> ImagePreview? {
        guard let source = CGImageSourceCreateWithURL(entry.url as CFURL, sourceOptions),
              let properties = properties(source),
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let pixels = (5...8).contains(orientation) ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixel, max(width, height))
        ]
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        let format = type?.preferredFilenameExtension ?? entry.url.pathExtension
        return ImagePreview(image: image, pixels: pixels, format: format.uppercased())
    }

    static func writeCopy(source url: URL, destination: URL, turns: Int, rect: CGRect, ratio: CropRatio, format: CopyFormat) throws {
        guard url.standardizedFileURL.resolvingSymlinksInPath() !=
                destination.standardizedFileURL.resolvingSymlinksInPath() else { throw LibraryError.originalDestination }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              let properties = properties(source) else { throw LibraryError.unsupported }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let raster = CGImageSourceCreateImageAtIndex(source, index, sourceOptions) else { throw LibraryError.unsupported }
        let orientation = properties[kCGImagePropertyOrientation] as? Int32 ?? 1
        let rotations: [Int32] = [1, 6, 3, 8]
        let image = CIImage(cgImage: raster).oriented(forExifOrientation: orientation)
            .oriented(forExifOrientation: rotations[turns % 4])
        let bounds = image.extent
        let crop = CropGeometry.pixelRect(rect, size: bounds.size, ratio: ratio)
        guard !crop.isEmpty else { throw LibraryError.exportFailed }
        let renderRect = CGRect(x: bounds.minX + crop.minX, y: bounds.maxY - crop.maxY,
                                width: crop.width, height: crop.height)
        let context = CIContext(options: [.cacheIntermediates: false])
        let outputSpace = raster.colorSpace?.model == .rgb ? raster.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)
        guard let colorSpace = outputSpace,
              let output = context.createCGImage(image, from: renderRect, format: .RGBA8, colorSpace: colorSpace) else {
            throw LibraryError.exportFailed
        }

        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".lume-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let writer = CGImageDestinationCreateWithURL(temporary as CFURL, format.type.identifier as CFString, 1, nil) else {
            throw LibraryError.exportFailed
        }
        let options: [CFString: Any] = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.94] : [:]
        CGImageDestinationAddImage(writer, output, options as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw LibraryError.exportFailed }
        guard rename(temporary.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func properties(_ source: CGImageSource) -> [CFString: Any]? {
        CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), sourceOptions) as? [CFString: Any]
    }
}

final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()
    static let previewLimit = 2048

    private final class CachedImage {
        let preview: ImagePreview
        init(_ preview: ImagePreview) { self.preview = preview }
    }

    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.withLock { cancelled = true } }
        var isCancelled: Bool { lock.withLock { cancelled } }
    }

    private enum CacheKind { case previews, thumbnails, none }

    private let previews = NSCache<NSString, CachedImage>()
    private let thumbnails = NSCache<NSString, CachedImage>()
    private let foreground = OperationQueue()
    private let background = OperationQueue()
    private let smallImages = OperationQueue()

    private init() {
        previews.totalCostLimit = 96 * 1024 * 1024
        thumbnails.totalCostLimit = 32 * 1024 * 1024
        thumbnails.countLimit = 640
        foreground.maxConcurrentOperationCount = 2
        foreground.qualityOfService = .userInitiated
        background.maxConcurrentOperationCount = 1
        background.qualityOfService = .utility
        smallImages.maxConcurrentOperationCount = 3
        smallImages.qualityOfService = .utility
    }

    func existingPreview(for entry: ImageEntry) -> ImagePreview? {
        previews.object(forKey: entry.cacheKey as NSString)?.preview
    }

    func thumbnail(for entry: ImageEntry) async -> ImagePreview? {
        await load(entry, maxPixel: 160, queue: smallImages, kind: .thumbnails)
    }

    func preview(for entry: ImageEntry, prefetch: Bool = false) async -> ImagePreview? {
        await load(entry, maxPixel: Self.previewLimit, queue: prefetch ? background : foreground, kind: .previews)
    }

    func detail(for entry: ImageEntry, maxPixel: Int) async -> ImagePreview? {
        await load(entry, maxPixel: maxPixel, queue: foreground, kind: .none)
    }

    private func load(_ entry: ImageEntry, maxPixel: Int, queue: OperationQueue,
                      kind: CacheKind) async -> ImagePreview? {
        let cancellation = Cancellation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.addOperation {
                    guard !cancellation.isCancelled else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let cache = switch kind {
                    case .previews: self.previews
                    case .thumbnails: self.thumbnails
                    case .none: nil as NSCache<NSString, CachedImage>?
                    }
                    let key = entry.cacheKey as NSString
                    if let value = cache?.object(forKey: key) {
                        continuation.resume(returning: value.preview)
                        return
                    }
                    let preview = ImageLibrary.preview(entry, maxPixel: maxPixel)
                    if let preview {
                        cache?.setObject(CachedImage(preview), forKey: key, cost: preview.image.bytesPerRow * preview.image.height)
                    }
                    continuation.resume(returning: cancellation.isCancelled ? nil : preview)
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }
}
