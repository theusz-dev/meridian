import SwiftUI

/// Suporte a PDF. Provisório: usa a miniatura do Quick Look e mostra só a primeira página.
enum PDFMedia {
    static let capabilities = MediaCapabilities(zoom: false, rotate: false, crop: false, saveCopy: false, fitWindow: true)

    /// Primeira página. `pixels` deve ser o tamanho da página e `caption`, o número de páginas.
    static func preview(_ entry: MediaEntry, maxPixel: Int) -> ImagePreview? {
        QuickLookPreview.make(entry, maxPixel: maxPixel)
    }
}

/// Visualizador de PDF exibido no lugar do `ImageCanvas`.
struct PDFStage: View {
    @ObservedObject var model: ViewerModel
    let entry: MediaEntry
    let preview: ImagePreview
    let isCurrent: Bool

    var body: some View {
        PosterStage(preview: preview)
    }
}

/// Estado da navegação compartilhado entre `PDFStage` e `PDFControls`.
@MainActor
final class PDFNavigation: ObservableObject {}

/// Controles de página exibidos acima da tira de miniaturas.
struct PDFControls: View {
    @ObservedObject var model: ViewerModel

    var body: some View { EmptyView() }
}
