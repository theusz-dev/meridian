import QuickLookThumbnailing
import SwiftUI

/// Exibe a imagem de capa de um arquivo, centralizada e ajustada à área disponível.
/// Serve de visualizador provisório para tipos que ainda não têm um próprio.
struct PosterStage: View {
    let preview: ImagePreview

    var body: some View {
        Image(decorative: preview.image, scale: 1)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum QuickLookPreview {
    /// Gera uma miniatura pelo Quick Look, como o Finder faz. Bloqueia a thread atual; chame fora da principal.
    static func make(_ entry: MediaEntry, maxPixel: Int) -> ImagePreview? {
        let side = CGFloat(max(maxPixel, 1))
        let request = QLThumbnailGenerator.Request(fileAt: entry.url, size: CGSize(width: side, height: side),
                                                   scale: 1, representationTypes: .thumbnail)
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: CGImage?
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
            result = representation?.cgImage
            done.signal()
        }
        guard done.wait(timeout: .now() + 10) == .success, let image = result else { return nil }
        return ImagePreview(image: image, pixels: CGSize(width: image.width, height: image.height),
                            format: entry.url.pathExtension.uppercased())
    }
}
