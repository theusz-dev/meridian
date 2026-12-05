import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

struct ImageEntry: Identifiable, Hashable, Sendable {
    let url: URL
    let modified: Date?
    let bytes: Int?
    let name: String
    var id: URL { url }
    var cacheKey: String { "\(url.absoluteString)|\(modified?.timeIntervalSinceReferenceDate ?? 0)|\(bytes ?? 0)" }

    init(url: URL, modified: Date?, bytes: Int?) {
        self.url = url
        self.modified = modified
        self.bytes = bytes
        name = url.lastPathComponent
    }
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

    static func inspectFile(_ url: URL) -> ImageEntry? {
        let file = url.standardizedFileURL
        guard accepts(file), let values = try? file.resourceValues(forKeys: keys),
              isImageFile(file, values: values) else { return nil }
        return entry(file, values: values)
    }

    static func read(_ url: URL) throws -> FolderContents {
        let input = url.standardizedFileURL
        let isDirectory = try input.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        let folder = isDirectory ? input : input.deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        )
        var images: [ImageEntry] = []
        for file in files {
            try Task.checkCancellation()
            guard accepts(file), let values = try? file.resourceValues(forKeys: keys),
                  isImageFile(file, values: values) else { continue }
            images.append(entry(file, values: values))
        }
        if !isDirectory && !images.contains(where: { $0.url == input }) {
            guard let source = CGImageSourceCreateWithURL(input as CFURL, sourceOptions),
                  CGImageSourceGetCount(source) > 0 else { throw LibraryError.unsupported }
            images.append(entry(input, values: try input.resourceValues(forKeys: keys)))
        }
        try Task.checkCancellation()
        images.sort { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.name < rhs.name : order == .orderedAscending
        }
        try Task.checkCancellation()
        return FolderContents(folder: folder, images: images, selection: isDirectory ? nil : input)
    }

    private static func isImageFile(_ url: URL, values: URLResourceValues) -> Bool {
        guard values.isDirectory != true else { return false }
        if values.isSymbolicLink == true {
            return (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        return values.isRegularFile == true
    }

    private static func entry(_ url: URL, values: URLResourceValues) -> ImageEntry {
        ImageEntry(url: url.standardizedFileURL, modified: values.contentModificationDate, bytes: values.fileSize)
    }

    static func preview(_ entry: ImageEntry, maxPixel: Int, preferEmbedded: Bool = false) -> ImagePreview? {
        guard let source = CGImageSourceCreateWithURL(entry.url as CFURL, sourceOptions) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = properties(source, at: index),
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let pixels = (5...8).contains(orientation) ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: !preferEmbedded,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: preferEmbedded,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixel, max(width, height))
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        let format = type?.preferredFilenameExtension ?? entry.url.pathExtension
        return ImagePreview(image: image, pixels: pixels, format: format.uppercased())
    }

    static func writeCopy(source url: URL, destination: URL, turns: Int, rect: CGRect, ratio: CropRatio, format: CopyFormat) throws {
        guard url.standardizedFileURL.resolvingSymlinksInPath() !=
                destination.standardizedFileURL.resolvingSymlinksInPath() else { throw LibraryError.originalDestination }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { throw LibraryError.unsupported }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = properties(source, at: index),
              let raster = CGImageSourceCreateImageAtIndex(source, index, sourceOptions) else { throw LibraryError.unsupported }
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

    private static func properties(_ source: CGImageSource, at index: Int) -> [CFString: Any]? {
        CGImageSourceCopyPropertiesAtIndex(source, index, sourceOptions) as? [CFString: Any]
    }
}

final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()
    static let previewLimit = 1024
    static let displayLimit = 2048

    private enum Kind: Hashable {
        case thumbnail
        case preview
        case detail(Int)

        var maxPixel: Int {
            switch self {
            case .thumbnail: 192
            case .preview: ImageCache.previewLimit
            case .detail(let limit): limit
            }
        }
    }

    private struct Request: Hashable {
        let entry: ImageEntry
        let kind: Kind
    }

    private final class CachedImage {
        let preview: ImagePreview
        let limit: Int

        init(preview: ImagePreview, limit: Int) {
            self.preview = preview
            self.limit = limit
        }
    }

    private typealias ResultCallback = CheckedContinuation<ImagePreview?, Never>

    // Access to subscriptions and jobs is protected by the cache lock.
    private final class Subscription: @unchecked Sendable {
        let id = UUID()
        var isCancelled = false
    }

    private final class Job {
        let id = UUID()
        let operation = BlockOperation()
        var started = false
        var subscribers: [UUID: ResultCallback] = [:]
    }

    private enum Submission {
        case ready(ImagePreview?)
        case attached
        case scheduled(BlockOperation)
    }

    private let previews = NSCache<NSString, CachedImage>()
    private let thumbnails = NSCache<NSString, CachedImage>()
    private let previewsQueue = OperationQueue()
    private let thumbnailsQueue = OperationQueue()
    private let refinementQueue = OperationQueue()
    private let zoomQueue = OperationQueue()
    private let lock = NSLock()
    private var jobs: [Request: Job] = [:]

    private init() {
        previews.totalCostLimit = 96 * 1024 * 1024
        thumbnails.totalCostLimit = 32 * 1024 * 1024
        thumbnails.countLimit = 640

        previewsQueue.maxConcurrentOperationCount = 3
        previewsQueue.qualityOfService = .userInitiated
        thumbnailsQueue.maxConcurrentOperationCount = 2
        thumbnailsQueue.qualityOfService = .utility
        refinementQueue.maxConcurrentOperationCount = 1
        refinementQueue.qualityOfService = .userInitiated
        zoomQueue.maxConcurrentOperationCount = 1
        zoomQueue.qualityOfService = .utility
    }

    func existingPreview(for entry: ImageEntry) -> ImagePreview? {
        previews.object(forKey: entry.cacheKey as NSString)?.preview
    }

    func thumbnail(for entry: ImageEntry) async -> ImagePreview? {
        await load(Request(entry: entry, kind: .thumbnail))
    }

    func preview(for entry: ImageEntry, prefetch: Bool = false) async -> ImagePreview? {
        await load(Request(entry: entry, kind: .preview), prefetch: prefetch)
    }

    func detail(for entry: ImageEntry, maxPixel: Int) async -> ImagePreview? {
        await load(Request(entry: entry, kind: .detail(min(max(maxPixel, 1), 6144))))
    }

    private func load(_ request: Request, prefetch: Bool = false) async -> ImagePreview? {
        let subscription = Subscription()
        let preview = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                enqueue(request, subscription: subscription, continuation: continuation, prefetch: prefetch)
            }
        } onCancel: {
            cancel(request, subscription: subscription)
        }
        return Task.isCancelled ? nil : preview
    }

    private func enqueue(_ request: Request, subscription: Subscription, continuation: ResultCallback, prefetch: Bool) {
        let submission: Submission = lock.withLock {
            guard !subscription.isCancelled else { return .ready(nil) }
            if let preview = cached(request) { return .ready(preview) }
            if let job = jobs[request] {
                job.subscribers[subscription.id] = continuation
                if !prefetch && !job.started { job.operation.queuePriority = .veryHigh }
                return .attached
            }

            let job = Job()
            job.subscribers[subscription.id] = continuation
            job.operation.queuePriority = prefetch ? .low : .veryHigh
            if prefetch { job.operation.qualityOfService = .utility }
            let id = job.id
            job.operation.addExecutionBlock { [self] in
                guard start(request, id: id) else { return }
                let preview = autoreleasepool { decode(request) }
                finish(request, id: id, preview: preview)
            }
            jobs[request] = job
            return .scheduled(job.operation)
        }

        switch submission {
        case .ready(let preview): continuation.resume(returning: preview)
        case .attached: break
        case .scheduled(let operation): queue(for: request.kind).addOperation(operation)
        }
    }

    private func queue(for kind: Kind) -> OperationQueue {
        switch kind {
        case .thumbnail: thumbnailsQueue
        case .preview: previewsQueue
        case .detail(let limit): limit <= Self.displayLimit ? refinementQueue : zoomQueue
        }
    }

    private func start(_ request: Request, id: UUID) -> Bool {
        lock.withLock {
            guard let job = jobs[request], job.id == id else { return false }
            job.started = true
            return true
        }
    }

    private func cancel(_ request: Request, subscription: Subscription) {
        let (callback, pending): (ResultCallback?, BlockOperation?) = lock.withLock {
            subscription.isCancelled = true
            guard let job = jobs[request] else { return (nil, nil) }
            let callback = job.subscribers.removeValue(forKey: subscription.id)
            if job.subscribers.isEmpty && !job.started {
                jobs.removeValue(forKey: request)
                return (callback, job.operation)
            }
            return (callback, nil)
        }
        pending?.cancel()
        callback?.resume(returning: nil)
    }

    private func finish(_ request: Request, id: UUID, preview: ImagePreview?) {
        let (callbacks, result): ([ResultCallback], ImagePreview?) = lock.withLock {
            guard let job = jobs[request], job.id == id else { return ([], nil) }
            jobs.removeValue(forKey: request)
            if let preview { store(preview, for: request) }
            return (Array(job.subscribers.values), cached(request) ?? preview)
        }
        for callback in callbacks { callback.resume(returning: result) }
    }

    private func cached(_ request: Request) -> ImagePreview? {
        let key = request.entry.cacheKey as NSString
        if request.kind == .thumbnail {
            return thumbnails.object(forKey: key)?.preview
        }
        guard let cached = previews.object(forKey: key) else { return nil }
        let pixels = cached.preview.pixels
        let required = min(request.kind.maxPixel, Int(max(pixels.width, pixels.height)))
        return cached.limit >= required ? cached.preview : nil
    }

    private func store(_ preview: ImagePreview, for request: Request) {
        let limit = request.kind.maxPixel
        guard limit <= Self.displayLimit else { return }
        let cache = request.kind == .thumbnail ? thumbnails : previews
        let key = request.entry.cacheKey as NSString
        guard (cache.object(forKey: key)?.limit ?? 0) < limit else { return }
        let cost = preview.image.bytesPerRow * preview.image.height
        cache.setObject(CachedImage(preview: preview, limit: limit), forKey: key, cost: cost)
    }

    private func decode(_ request: Request) -> ImagePreview? {
        let maxPixel = request.kind.maxPixel
        if request.kind == .thumbnail, let preview = existingPreview(for: request.entry),
           let thumbnail = resizedThumbnail(preview, maxPixel: maxPixel) {
            return thumbnail
        }
        return ImageLibrary.preview(request.entry, maxPixel: maxPixel, preferEmbedded: request.kind == .thumbnail)
    }

    private func resizedThumbnail(_ preview: ImagePreview, maxPixel: Int) -> ImagePreview? {
        let image = preview.image
        let largest = max(image.width, image.height)
        guard largest > maxPixel else { return preview }
        let scale = Double(maxPixel) / Double(largest)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let space = image.colorSpace?.model == .rgb ? image.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)
        guard let space, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                bytesPerRow: 0, space: space,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let thumbnail = context.makeImage() else { return nil }
        return ImagePreview(image: thumbnail, pixels: preview.pixels, format: preview.format)
    }
}
