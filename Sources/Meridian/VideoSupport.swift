import SwiftUI

/// Suporte a vídeo. Provisório: usa a miniatura do Quick Look e mostra só a capa.
enum VideoMedia {
    static let capabilities = MediaCapabilities(zoom: false, rotate: false, crop: false, saveCopy: false, fitWindow: true)

    /// Capa do vídeo. `pixels` deve ser a resolução natural do vídeo e `caption`, a duração.
    static func preview(_ entry: MediaEntry, maxPixel: Int) -> ImagePreview? {
        QuickLookPreview.make(entry, maxPixel: maxPixel)
    }
}

/// Visualizador de vídeo exibido no lugar do `ImageCanvas`.
struct VideoStage: View {
    @ObservedObject var model: ViewerModel
    let entry: MediaEntry
    let preview: ImagePreview
    let isCurrent: Bool

    var body: some View {
        PosterStage(preview: preview)
    }
}

/// Estado da reprodução compartilhado entre `VideoStage` e `VideoControls`.
@MainActor
final class VideoPlayback: ObservableObject {}

/// Controles de reprodução exibidos acima da tira de miniaturas.
struct VideoControls: View {
    @ObservedObject var model: ViewerModel

    var body: some View { EmptyView() }
}
