import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Alterações feitas no próprio arquivo: girar e recortar a foto e mover para o Lixo.
enum PhotoFiles {
    /// Avisa as outras janelas, com a URL em `object`, que um arquivo foi girado, recortado ou movido para o Lixo.
    static let didChange = Notification.Name("MeridianPhotoFilesDidChange")

    /// Uma alteração por vez: dois giros seguidos se somam, e o app pode esperar a última gravação ao encerrar.
    private static let queue = DispatchQueue(label: "Meridian.PhotoFiles", qos: .userInitiated)

    enum RewriteError: LocalizedError {
        case unsupportedFormat, readOnly, failed

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat: "este formato não permite salvar"
            case .readOnly: "sem permissão para alterar o arquivo"
            case .failed: "não foi possível salvar"
            }
        }
    }

    /// Entra na fila antes de retornar, para `waitForPendingChanges` contar com esta gravação.
    static func rotate(_ url: URL, turns: Int, completion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        queue.async {
            let result = Result { try writeRotation(of: url, turns: turns) }
            Task { @MainActor in completion(result) }
        }
    }

    /// Versão que bloqueia a thread atual, para fechar a janela ou encerrar o app.
    static func rotateNow(_ url: URL, turns: Int) {
        queue.sync { try? writeRotation(of: url, turns: turns) }
    }

    static func waitForPendingChanges() {
        queue.sync {}
    }

    static func moveToTrash(_ url: URL) async -> Result<Void, Error> {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Result { try FileManager.default.trashItem(at: url, resultingItemURL: nil) })
            }
        }
    }

    // MARK: Regravação

    private static let writableTypes: [UTType] = [.jpeg, .heic, .tiff, .png, .bmp]

    /// Se o formato aceita ser regravado, pelo que já se sabe do arquivo sem abri-lo de novo.
    static func canRewrite(_ entry: MediaEntry, preview: ImagePreview) -> Bool {
        guard entry.kind == .image, !preview.isAnimated, !isRaw(entry.url),
              let type = UTType(filenameExtension: preview.format.lowercased()) else { return false }
        return writableTypes.contains(type)
    }

    private static func isRaw(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true
    }

    private struct Original {
        let data: Data
        let source: CGImageSource
        let type: UTType
        let properties: [CFString: Any]
        var orientation: Int { properties[kCGImagePropertyOrientation] as? Int ?? 1 }
    }

    /// Abre o arquivo, entrega um gravador do mesmo formato a `write`, que devolve a orientação gravada, e só troca o
    /// arquivo pelo novo depois de pronto e conferido.
    private static func rewrite(_ original: URL, _ write: (Original, CGImageDestination, URL) throws -> Int) throws {
        let url = original.resolvingSymlinksInPath()
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String) else {
            throw RewriteError.failed
        }
        // Um RAW pode se apresentar como TIFF; regravá-lo perderia os dados do sensor. E arquivos com várias imagens
        // (animações, TIFF de várias páginas) não se regravam sem perdas.
        guard !isRaw(url), writableTypes.contains(type), CGImageSourceGetCount(source) == 1 else {
            throw RewriteError.unsupportedFormat
        }
        let files = FileManager.default
        let folder = url.deletingLastPathComponent()
        guard files.isWritableFile(atPath: url.path), files.isWritableFile(atPath: folder.path) else {
            throw RewriteError.readOnly
        }

        let temporary = folder.appendingPathComponent(".meridian-\(UUID().uuidString).\(url.pathExtension)")
        defer { try? files.removeItem(at: temporary) }
        guard let writer = CGImageDestinationCreateWithURL(temporary as CFURL, identifier, 1, nil) else {
            throw RewriteError.unsupportedFormat
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let expected = try write(Original(data: data, source: source, type: type, properties: properties), writer, temporary)

        guard let check = CGImageSourceCreateWithURL(temporary as CFURL, nil), CGImageSourceGetCount(check) == 1,
              let result = CGImageSourceCopyPropertiesAtIndex(check, 0, nil) as? [CFString: Any],
              result[kCGImagePropertyOrientation] as? Int ?? 1 == expected else { throw RewriteError.failed }
        // Mantém data de criação, etiquetas do Finder e permissões do original.
        _ = try files.replaceItemAt(url, withItemAt: temporary)
    }

    // MARK: Recorte

    /// Troca a foto pelo recorte, no mesmo formato e com os metadados do original. `rect` e `ratio` são os do recorte
    /// na tela, que mostra a foto com `turns` quartos de volta ainda não gravados.
    static func crop(_ url: URL, turns: Int, rect: CGRect, ratio: CropRatio) async -> Result<Void, Error> {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Result { try writeCrop(of: url, turns: turns, rect: rect, ratio: ratio) })
            }
        }
    }

    private static func writeCrop(of url: URL, turns: Int, rect: CGRect, ratio: CropRatio) throws {
        try rewrite(url) { original, writer, _ in
            // As camadas de um TIFF do Photoshop se perderiam.
            if original.type == .tiff, original.data.range(of: Data("Adobe Photoshop Document Data Block".utf8)) != nil {
                throw RewriteError.unsupportedFormat
            }
            guard let image = CGImageSourceCreateImageAtIndex(original.source, 0, nil) else { throw RewriteError.failed }
            // Corta os pixels como estão no arquivo e mantém a orientação, sem converter cor nem profundidade.
            let orientation = orientation(original.orientation, turned: turns)
            let stored = CIImage(cgImage: image)
            let transform = stored.orientationTransform(forExifOrientation: Int32(orientation))
            let shown = stored.extent.applying(transform)
            let crop = CropGeometry.pixelRect(rect, size: shown.size, ratio: ratio)
            let area = CGRect(x: shown.minX + crop.minX, y: shown.maxY - crop.maxY, width: crop.width, height: crop.height)
                .applying(transform.inverted())
            let pixels = CGRect(x: area.minX.rounded(), y: (stored.extent.height - area.maxY).rounded(),
                                width: area.width.rounded(), height: area.height.rounded())
            guard !crop.isEmpty, let cropped = image.cropping(to: pixels) else { throw RewriteError.failed }

            var options: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
            for key in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { options[key] = original.properties[key] }
            if [.jpeg, .heic].contains(original.type) { options[kCGImageDestinationLossyCompressionQuality] = 0.94 }
            if let tiff = original.properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
               original.type == .tiff, let compression = tiff[kCGImagePropertyTIFFCompression] {
                options[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: compression]
            }
            if let metadata = CGImageSourceCopyMetadataAtIndex(original.source, 0, nil).flatMap(CGImageMetadataCreateMutableCopy) {
                for (key, value) in [(kCGImagePropertyExifPixelXDimension, cropped.width), (kCGImagePropertyExifPixelYDimension, cropped.height)] {
                    CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyExifDictionary, key, value as CFNumber)
                }
                CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation,
                                                             orientation as CFNumber)
                CGImageDestinationAddImageAndMetadata(writer, cropped, metadata, options as CFDictionary)
            } else {
                CGImageDestinationAddImage(writer, cropped, options as CFDictionary)
            }
            guard CGImageDestinationFinalize(writer) else { throw RewriteError.failed }
            return orientation
        }
    }

    // MARK: Giro

    /// Grava o giro sem recomprimir a foto. JPEG, HEIC e TIFF mudam só a orientação nos metadados; PNG e BMP, que
    /// muitos programas abrem ignorando a orientação, têm os próprios pixels reposicionados.
    private static func writeRotation(of url: URL, turns: Int) throws {
        try rewrite(url) { original, writer, temporary in
            if [.png, .bmp].contains(original.type), original.orientation == 1,
               let image = CGImageSourceCreateImageAtIndex(original.source, 0, nil),
               let rotated = rotatedPixels(of: image, turns: turns) {
                CGImageDestinationAddImage(writer, rotated, original.properties as CFDictionary)
                guard CGImageDestinationFinalize(writer) else { throw RewriteError.failed }
                return 1
            }
            guard original.type != .bmp else { throw RewriteError.unsupportedFormat }
            let orientation = orientation(original.orientation, turned: turns)
            let options = [kCGImageDestinationOrientation: orientation] as CFDictionary
            guard CGImageDestinationCopyImageSource(writer, original.source, options, nil) else { throw RewriteError.failed }
            // Camadas e outros dados que o sistema não conhece (TIFF do Photoshop) ficariam de fora da cópia.
            let size = original.data.count
            let written = (try? FileManager.default.attributesOfItem(atPath: temporary.path)[.size] as? Int) ?? 0
            guard size - written <= max(64 * 1024, size / 50) else { throw RewriteError.unsupportedFormat }
            return orientation
        }
    }

    /// Orientação EXIF depois de `turns` quartos de volta no sentido horário.
    static func orientation(_ orientation: Int, turned turns: Int) -> Int {
        let cycle = [2, 7, 4, 5].contains(orientation) ? [2, 7, 4, 5] : [1, 6, 3, 8]
        return cycle[((cycle.firstIndex(of: orientation) ?? 0) + turns % 4 + 4) % 4]
    }

    /// Reposiciona os bytes de cada pixel, sem passar por conversão de cor nem de transparência.
    private static func rotatedPixels(of image: CGImage, turns: Int) -> CGImage? {
        let quarter = (turns % 4 + 4) % 4
        let size = image.bitsPerPixel / 8
        guard image.bitsPerPixel.isMultiple(of: 8), size > 0, let space = image.colorSpace,
              let data = image.dataProvider?.data, let input = CFDataGetBytePtr(data),
              CFDataGetLength(data) >= (image.height - 1) * image.bytesPerRow + image.width * size else { return nil }
        let (width, height, stride) = (image.width, image.height, image.bytesPerRow)
        let (newWidth, newHeight) = quarter.isMultiple(of: 2) ? (width, height) : (height, width)
        var output = Data(count: newWidth * newHeight * size)
        output.withUnsafeMutableBytes { buffer in
            guard var target = buffer.baseAddress else { return }
            for y in 0..<newHeight {
                for x in 0..<newWidth {
                    let (column, row) = switch quarter {
                    case 1: (y, height - 1 - x)
                    case 2: (width - 1 - x, height - 1 - y)
                    case 3: (width - 1 - y, x)
                    default: (x, y)
                    }
                    target.copyMemory(from: input + row * stride + column * size, byteCount: size)
                    target += size
                }
            }
        }
        guard let provider = CGDataProvider(data: output as CFData) else { return nil }
        return CGImage(width: newWidth, height: newHeight, bitsPerComponent: image.bitsPerComponent,
                       bitsPerPixel: image.bitsPerPixel, bytesPerRow: newWidth * size, space: space,
                       bitmapInfo: image.bitmapInfo, provider: provider, decode: image.decode,
                       shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent)
    }
}
