import PDFKit
import SwiftUI

/// Suporte a PDF: capa desenhada a partir da primeira página e leitura contínua com o PDFKit.
enum PDFMedia {
    static let capabilities = MediaCapabilities(zoom: true, rotate: false, crop: false, saveCopy: false, fitWindow: true)

    /// Primeira página sobre fundo branco. `pixels` é o tamanho da página em pontos e `caption`, o número de páginas.
    /// PDFs protegidos por senha usam a miniatura do Quick Look; arquivos ilegíveis devolvem `nil`.
    static func preview(_ entry: MediaEntry, maxPixel: Int) -> ImagePreview? {
        switch PDFCover.render(entry.url, maxPixel: maxPixel) {
        case let .success(cover):
            return ImagePreview(image: cover.image, pixels: cover.pageSize, format: "PDF",
                                caption: PDFCover.caption(pageCount: cover.pageCount))
        case .failure(.locked):
            return QuickLookPreview.make(entry, maxPixel: maxPixel).map {
                ImagePreview(image: $0.image, pixels: $0.pixels, format: "PDF")
            }
        case .failure(.unreadable):
            return nil
        }
    }
}

/// Visualizador de PDF exibido no lugar do `ImageCanvas`. Mostra a capa enquanto o documento carrega.
struct PDFStage: View {
    @ObservedObject var model: ViewerModel
    let entry: MediaEntry
    let preview: ImagePreview
    let isCurrent: Bool
    @State private var state = LoadState.loading
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum LoadState {
        case loading, ready(PDFDocument), locked, failed

        var isReady: Bool {
            if case .ready = self { true } else { false }
        }
    }

    var body: some View {
        ZStack {
            if case let .ready(document) = state {
                PDFCanvas(model: model, entry: entry, document: document, isCurrent: isCurrent)
                    .transition(.opacity)
            } else {
                PosterStage(preview: preview)
                    .padding(12)
                    .transition(.opacity)
                if case .locked = state {
                    Label("PDF protegido por senha", systemImage: "lock.fill")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .pdfGlass(in: Capsule())
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.isReady)
        .task(id: entry.url) { await load() }
    }

    private func load() async {
        let url = entry.url
        // O PDFDocument lê o índice do arquivo ao abrir; fora da thread principal para não travar a navegação.
        let loaded = await Task.detached(priority: .userInitiated) { LoadedDocument(PDFDocument(url: url)) }.value
        guard !Task.isCancelled else { return }
        guard let document = loaded.document else {
            state = .failed
            return
        }
        if document.isLocked && !document.unlock(withPassword: "") {
            state = .locked
        } else if document.pageCount == 0 {
            state = .failed
        } else {
            state = .ready(document)
        }
    }
}

/// Leva o documento aberto em segundo plano até a thread principal, que passa a ser a única a usá-lo.
private struct LoadedDocument: @unchecked Sendable {
    let document: PDFDocument?
    init(_ document: PDFDocument?) { self.document = document }
}

/// Estado da navegação compartilhado entre `PDFStage` e `PDFControls`.
@MainActor
final class PDFNavigation: ObservableObject {
    /// Página atual, a partir de 1. Zero enquanto nenhum documento está aberto.
    @Published private(set) var page = 0
    @Published private(set) var pageCount = 0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    private weak var reader: PDFReader?
    /// Leitor que instalou o `ViewerModel.mediaKeyHandler` por último.
    var keyOwner: ObjectIdentifier?

    func show(_ reader: PDFReader, page: Int, count: Int) {
        self.reader = reader
        if self.page != page { self.page = page }
        if pageCount != count { pageCount = count }
        let back = reader.canGoToPreviousPage
        let forward = reader.canGoToNextPage
        if canGoBack != back { canGoBack = back }
        if canGoForward != forward { canGoForward = forward }
    }

    /// Esquece o leitor, se ainda for o atual (ou se ele já foi liberado, quando `reader` é `nil`).
    func clear(_ reader: PDFReader?) {
        guard self.reader === reader else { return }
        self.reader = nil
        page = 0
        pageCount = 0
        canGoBack = false
        canGoForward = false
    }

    func previousPage() { reader?.goToPreviousPage() }
    func nextPage() { reader?.goToNextPage() }
}

/// Controles de página exibidos acima da tira de miniaturas: ‹ 3 de 12 ›. Somem em documentos de uma página.
struct PDFControls: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        PageControls(navigation: model.pdf)
    }

    private struct PageControls: View {
        @ObservedObject var navigation: PDFNavigation

        var body: some View {
            if navigation.pageCount > 1 {
                HStack(spacing: 2) {
                    PageButton(symbol: "chevron.left", label: "Página anterior", action: navigation.previousPage)
                        .disabled(!navigation.canGoBack)
                    Text("\(navigation.page) de \(navigation.pageCount)")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 4)
                        .fixedSize()
                        .accessibilityLabel("Página \(navigation.page) de \(navigation.pageCount)")
                    PageButton(symbol: "chevron.right", label: "Próxima página", action: navigation.nextPage)
                        .disabled(!navigation.canGoForward)
                }
                .padding(3)
                .pdfGlass(in: Capsule())
                .fixedSize()
                .padding(.bottom, 10)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Páginas do PDF")
            }
        }
    }

    private struct PageButton: View {
        let symbol: String
        let label: String
        let action: () -> Void
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false

        var body: some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.white.opacity(enabled ? 0.92 : 0.3))
            .background(Circle().fill(Color.white.opacity(enabled && hover ? 0.1 : 0)))
            .onHover { hover = $0 }
            .help(label)
            .accessibilityLabel(label)
        }
    }
}

private extension View {
    /// Mesmo vidro dos controles flutuantes do `ViewerView`, onde o modificador é privado.
    @ViewBuilder
    func pdfGlass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            materialGlass(in: shape)
        }
        #else
        materialGlass(in: shape)
        #endif
    }

    private func materialGlass<S: Shape>(in shape: S) -> some View {
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.stroke(Color.white.opacity(0.16), lineWidth: 0.5).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
    }
}
