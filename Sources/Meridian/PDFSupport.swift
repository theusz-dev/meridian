import PDFKit
import SwiftUI

/// Suporte a PDF: capa desenhada a partir da primeira página e leitura contínua com o PDFKit.
enum PDFMedia {
    static let capabilities = MediaCapabilities(zoom: true, rotate: false, crop: false, saveCopy: false, fitWindow: true)

    /// Primeira página sobre fundo branco. `pixels` é o tamanho da página em pontos e `caption`, o número de páginas.
    /// PDFs protegidos por senha usam a miniatura do Quick Look, se houver, e o tamanho A4 até serem abertos;
    /// arquivos ilegíveis devolvem `nil`.
    static func preview(_ entry: MediaEntry, maxPixel: Int) -> ImagePreview? {
        switch PDFCover.render(entry.url, maxPixel: maxPixel) {
        case let .success(cover):
            return ImagePreview(image: cover.image, pixels: cover.pageSize, format: "PDF",
                                caption: PDFCover.caption(pageCount: cover.pageCount))
        case .failure(.locked):
            guard let image = QuickLookPreview.make(entry, maxPixel: maxPixel)?.image ?? blank else { return nil }
            return ImagePreview(image: image, pixels: CGSize(width: 595, height: 842), format: "PDF")
        case .failure(.unreadable):
            return nil
        }
    }

    /// Imagem transparente para o PDF protegido que nem o Quick Look consegue mostrar.
    private static var blank: CGImage? {
        CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
            .makeImage()
    }
}

/// Visualizador de PDF exibido no lugar do `ImageCanvas`. Mostra a capa enquanto o documento carrega
/// e pede a senha dos documentos protegidos.
struct PDFStage: View {
    @ObservedObject var model: ViewerModel
    let entry: MediaEntry
    let preview: ImagePreview
    let isCurrent: Bool
    @State private var state = LoadState.loading
    @AppStorage(PDFTheme.defaultsKey) private var theme = PDFTheme.normal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum LoadState {
        case loading, ready(PDFDocument, needsPassword: Bool), locked(PDFDocument), failed

        var phase: Int {
            switch self {
            case .loading, .failed: 0
            case .ready: 1
            case .locked: 2
            }
        }
    }

    var body: some View {
        ZStack {
            switch state {
            case let .ready(document, needsPassword):
                PDFCanvas(model: model, entry: entry, document: document, needsPassword: needsPassword, isCurrent: isCurrent,
                          theme: theme)
                    .transition(.opacity)
            case let .locked(document):
                PDFPasswordPrompt(isCurrent: isCurrent, move: model.move) { unlock(document, with: $0) }
                    .transition(.opacity)
            case .loading, .failed:
                PosterStage(preview: preview)
                    .pdfTheme(theme)
                    .padding(12)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.phase)
        .task(id: entry.url) {
            await load()
            // Quem gera o PDF (o LaTeX, um editor) pode regravá-lo enquanto ele está aberto.
            for await _ in FileWatcher.changes(of: entry.url) {
                await reload()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: PDFEdits.didDiscard)) { note in
            guard (note.object as? URL) == entry.url.standardizedFileURL else { return }
            Task { await reload(force: true) }
        }
    }

    private func load() async {
        let url = entry.url
        // Um PDF com anotações ainda não salvas volta como ficou, e não como está no disco.
        if let edited = PDFEdits.context(for: url) {
            state = .ready(edited.document, needsPassword: edited.needsPassword)
            return
        }
        // O PDFDocument lê o índice do arquivo ao abrir; fora da thread principal para não travar a navegação.
        let loaded = await Task.detached(priority: .userInitiated) { LoadedDocument(PDFDocument(url: url)) }.value
        guard !Task.isCancelled else { return }
        guard let document = loaded.document else {
            state = .failed
            return
        }
        if document.isLocked && !document.unlock(withPassword: "") {
            if let password = PDFPasswords.password(for: url), document.unlock(withPassword: password) {
                state = document.pageCount == 0 ? .failed : .ready(document, needsPassword: true)
            } else {
                state = .locked(document)
            }
        } else if document.pageCount == 0 {
            state = .failed
        } else {
            state = .ready(document, needsPassword: false)
        }
    }

    /// O arquivo mudou no disco: abre de novo e troca o documento sem sair do ponto de leitura. Com alterações
    /// não salvas, continua no documento editado; `force`, depois de descartá-las, lê o disco mesmo assim.
    private func reload(force: Bool = false) async {
        guard force || !PDFEdits.isEdited(entry.url) else { return }
        guard case .ready = state else {
            // Talvez o PDF ainda estivesse sendo gravado quando foi aberto, ou a senha tenha mudado.
            await load()
            return
        }
        let url = entry.url
        let loaded = await Task.detached(priority: .userInitiated) { LoadedDocument(PDFDocument(url: url)) }.value
        guard !Task.isCancelled, case .ready = state, let document = loaded.document else { return }
        var needsPassword = false
        if document.isLocked && !document.unlock(withPassword: "") {
            guard let password = PDFPasswords.password(for: url), document.unlock(withPassword: password) else { return }
            needsPassword = true
        }
        // Uma gravação ainda pela metade fica para a próxima mudança; até lá, segue o documento anterior.
        guard document.pageCount > 0 else { return }
        state = .ready(document, needsPassword: needsPassword)
        // Depois do próprio Salvar, o arquivo novo no disco é o que já está na tela: troca sem aviso.
        if isCurrent && !force && !PDFEdits.isOwnSave(url) { model.pdfDidReload() }
    }

    private func unlock(_ document: PDFDocument, with password: String) -> Bool {
        guard document.unlock(withPassword: password) else { return false }
        PDFPasswords.remember(password, for: entry.url)
        state = document.pageCount == 0 ? .failed : .ready(document, needsPassword: true)
        return true
    }
}

/// Leva o documento aberto em segundo plano até a thread principal, que passa a ser a única a usá-lo.
private struct LoadedDocument: @unchecked Sendable {
    let document: PDFDocument?
    init(_ document: PDFDocument?) { self.document = document }
}

/// Estado da leitura compartilhado entre o `PDFReader` do documento atual, os controles e os menus.
@MainActor
final class PDFNavigation: ObservableObject {
    struct State: Equatable {
        /// Página atual, a partir de 1. Zero enquanto nenhum documento está aberto.
        var page = 0
        var pageCount = 0
        var canGoBack = false
        var canGoForward = false
        /// Ajuste em uso; `nil` com zoom livre.
        var fit: PDFFit?
        /// Tamanho da página atual em pontos.
        var pageSize = CGSize.zero
        /// Página para onde Voltar (⌘[) e Avançar (⌘]) levam, a partir de 1; `nil` sem salto para desfazer ou refazer.
        var backPage: Int?
        var forwardPage: Int?
        var layout = PDFLayout.continuous
        var coverAlone = false
        /// Giro das páginas na tela.
        var turns = PDFTurns()
    }

    @Published private(set) var state = State()
    @Published private(set) var details: PDFDetails?
    /// Páginas e sumário do documento, para a barra lateral.
    @Published private(set) var contents: PDFContents?
    /// O número da página virou um campo para digitar a página de destino.
    @Published var isEnteringPage = false
    /// A apresentação está aberta, cobrindo a tela.
    @Published private(set) var isPresenting = false
    /// Modo marcador: o texto selecionado ganha o destaque (ou o estilo escolhido) ao soltar o botão.
    @Published var isMarking = false
    private weak var reader: PDFReader?
    /// Leitor que instalou o `ViewerModel.mediaKeyHandler` por último.
    var keyOwner: ObjectIdentifier?

    /// Há um documento aberto e pronto para leitura.
    var isReady: Bool { reader != nil && state.pageCount > 0 }
    var canPrint: Bool { reader?.canPrint == true }
    var canAnnotate: Bool { reader?.canAnnotate == true }
    /// Leitor do documento atual, para quem precisa ir além dos comandos daqui.
    var activeReader: PDFReader? { reader }
    var hasTextSelection: Bool { reader?.hasTextSelection == true }
    /// Desfazer e Refazer do documento atual.
    var undoManager: UndoManager? { reader?.undoManager }

    func show(_ reader: PDFReader, state: State, details: PDFDetails?, contents: PDFContents?) {
        self.reader = reader
        if self.state != state { self.state = state }
        if self.details != details { self.details = details }
        if self.contents != contents { self.contents = contents }
    }

    /// Esquece o leitor, se ainda for o atual (ou se ele já foi liberado, quando `reader` é `nil`).
    func clear(_ reader: PDFReader?) {
        guard self.reader === reader else { return }
        self.reader = nil
        state = State()
        details = nil
        contents = nil
        isEnteringPage = false
        isPresenting = false
        isMarking = false
    }

    func previousPage() { reader?.goToPreviousPage() }
    func setLayout(_ layout: PDFLayout) { reader?.setLayout(layout, coverAlone: state.coverAlone) }
    func setCoverAlone(_ coverAlone: Bool) { reader?.setLayout(state.layout, coverAlone: coverAlone) }
    func goBack() { reader?.goBack() }
    func goForward() { reader?.goForward() }
    /// Gira a página atual, ou todas, em quartos de volta (positivo no sentido horário), só na tela.
    func rotate(by delta: Int, allPages: Bool = false) { reader?.rotate(by: delta, allPages: allPages) }
    func resetRotation() { reader?.resetRotation() }
    func present() { reader?.present() }
    func endPresentation() { reader?.endPresentation() }
    func setPresenting(_ presenting: Bool) { isPresenting = presenting }

    /// Vai para a página, contada a partir de 0, pela barra lateral.
    func goToPage(index: Int) { reader?.goToPage(index: index) }

    /// Vai para o ponto do documento a que o item do sumário leva.
    func go(to item: PDFOutlineItem) {
        guard let destination = contents?.destination(of: item) else { return }
        reader?.go(to: destination)
    }

    func nextPage() { reader?.goToNextPage() }
    func mark(_ kind: PDFMarkupKind) { reader?.markSelection(kind) }
    func addNote() { reader?.addNote() }
    func syncForms() { reader?.syncForms() }
    func writeCopy(to url: URL) throws {
        guard let reader else { throw CocoaError(.fileWriteUnknown) }
        try reader.writeCopy(to: url)
    }

    /// Liga ou desliga o marcador. Ao ligar com texto já selecionado, marca esse texto.
    func toggleMarking() {
        isMarking.toggle()
        if isMarking && hasTextSelection { mark(.current) }
        if !isMarking { reader?.focusDocument() }
    }
    func fit(_ fit: PDFFit) { reader?.setFit(fit) }
    func printDocument() { reader?.printDocument() }

    /// Abre o campo para digitar a página, em documentos com mais de uma.
    func beginPageEntry() {
        if state.pageCount > 1 { isEnteringPage = true }
    }

    /// Vai para a página digitada e fecha o campo. Devolve `false`, com o campo aberto, se a página não existir.
    func goToPage(_ text: String) -> Bool {
        guard reader?.goToPage(text) == true else { return false }
        endPageEntry()
        return true
    }

    /// Fecha o campo da página; `returnFocus` devolve o teclado ao documento.
    func endPageEntry(returnFocus: Bool = true) {
        guard isEnteringPage else { return }
        isEnteringPage = false
        if returnFocus { reader?.focusDocument() }
    }
}

/// Controles de página exibidos acima da tira de miniaturas: ‹ 3 de 12 › ⋯. Somem em documentos de uma página.
struct PDFControls: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        PageControls(navigation: model.pdf, find: model.pdfSearch.open, export: model.exportPDFPage,
                     edited: model.isCurrentPDFEdited, save: { model.savePDF() }, saveCopy: model.savePDFCopy)
    }

    private struct PageControls: View {
        @ObservedObject var navigation: PDFNavigation
        let find: () -> Void
        let export: () -> Void
        let edited: Bool
        let save: () -> Void
        let saveCopy: () -> Void

        var body: some View {
            let state = navigation.state
            if state.pageCount > 0 {
                HStack(spacing: 2) {
                    if state.pageCount > 1 {
                        if let back = state.backPage {
                            ReturnButton(page: back, action: navigation.goBack)
                        }
                        PDFRoundButton(symbol: "chevron.left", label: "Página anterior", action: navigation.previousPage)
                            .disabled(!state.canGoBack)
                        PageIndicator(navigation: navigation)
                        PDFRoundButton(symbol: "chevron.right", label: "Próxima página", action: navigation.nextPage)
                            .disabled(!state.canGoForward)
                        if let forward = state.forwardPage {
                            PDFRoundButton(symbol: "arrow.uturn.forward", label: "Avançar para a página \(forward) (⌘])",
                                           action: navigation.goForward)
                        }
                    }
                    if navigation.canAnnotate {
                        MarkerButton(navigation: navigation)
                    }
                    OptionsMenu(navigation: navigation, find: find, export: export, edited: edited, save: save, saveCopy: saveCopy)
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

    /// Aparece depois de um salto (link, sumário, miniatura, Ir para página) e leva de volta ao ponto de partida.
    private struct ReturnButton: View {
        let page: Int
        let action: () -> Void
        @State private var hover = false

        var body: some View {
            Button(action: action) {
                Label("Voltar", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 11.5, weight: .medium))
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(MeridianTheme.backdrop)
            .background(MeridianTheme.accent.opacity(hover ? 0.85 : 1), in: Capsule())
            .onHover { hover = $0 }
            .help("Voltar à página \(page) (⌘[)")
            .accessibilityLabel("Voltar à página \(page)")
            .padding(.trailing, 4)
        }
    }

    /// "3 de 12". Um clique (ou ⌥⌘G) troca o número por um campo para digitar a página.
    private struct PageIndicator: View {
        @ObservedObject var navigation: PDFNavigation
        @State private var text = ""
        @FocusState private var focused: Bool

        var body: some View {
            let state = navigation.state
            Group {
                if navigation.isEnteringPage {
                    HStack(spacing: 5) {
                        TextField("", text: $text)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.center)
                            .frame(width: CGFloat(max(String(state.pageCount).count, 2)) * 8 + 10)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .focused($focused)
                            .onSubmit(submit)
                            .onExitCommand { navigation.endPageEntry() }
                            .accessibilityLabel("Ir para a página")
                        Text("de \(state.pageCount)")
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .onAppear {
                        text = "\(state.page)"
                        DispatchQueue.main.async { focused = true }
                    }
                    .onChange(of: focused) { _, isFocused in
                        if !isFocused { navigation.endPageEntry(returnFocus: false) }
                    }
                } else {
                    Button(action: navigation.beginPageEntry) {
                        Text("\(state.page) de \(state.pageCount)")
                            .foregroundStyle(.white.opacity(0.75))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Ir para uma página (⌥⌘G)")
                    .accessibilityLabel("Página \(state.page) de \(state.pageCount)")
                    .accessibilityHint("Digite o número de outra página")
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .monospacedDigit()
            .padding(.horizontal, 4)
            .fixedSize()
        }

        private func submit() {
            if !navigation.goToPage(text) { NSSound.beep() }
        }
    }

    /// Marcador: ligado, o texto selecionado ganha o destaque ao soltar o botão. O clique com o botão direito
    /// escolhe a cor e o estilo.
    private struct MarkerButton: View {
        @ObservedObject var navigation: PDFNavigation
        @AppStorage(PDFMarkupColor.defaultsKey) private var color = PDFMarkupColor.yellow
        @AppStorage(PDFMarkupKind.defaultsKey) private var kind = PDFMarkupKind.highlight
        @State private var hover = false

        var body: some View {
            let on = navigation.isMarking
            Button(action: navigation.toggleMarking) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(on ? Color(nsColor: color.color) : Color.white.opacity(0.92))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(on ? 0.2 : hover ? 0.1 : 0)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .contextMenu { MarkerChoices() }
            .help(on ? "Marcador ligado: selecione um texto para marcá-lo. Clique para desligar."
                     : "Marcador: selecione um texto para marcá-lo. Clique com o botão direito para escolher a cor.")
            .accessibilityLabel("Marcador")
            .accessibilityValue(on ? "Ligado" : "Desligado")
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    /// Busca, ajuste, exibição, tema, giro, ir para página, exportação e impressão, num menu para não aumentar a barra.
    private struct OptionsMenu: View {
        @ObservedObject var navigation: PDFNavigation
        let find: () -> Void
        let export: () -> Void
        let edited: Bool
        let save: () -> Void
        let saveCopy: () -> Void
        @AppStorage(PDFTheme.defaultsKey) private var theme = PDFTheme.normal

        var body: some View {
            Menu {
                Button("Buscar… (⌘F)", action: find)
                Button("Apresentar (⌥⌘P)", action: navigation.present)
                Divider()
                Toggle("Ajustar à janela (⌘0)", isOn: fitBinding(.page))
                Toggle("Ajustar à largura (⌘2)", isOn: fitBinding(.width))
                Divider()
                Picker("Exibição", selection: Binding(get: { navigation.state.layout }, set: navigation.setLayout)) {
                    ForEach(PDFLayout.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Capa separada", isOn: Binding(get: { navigation.state.coverAlone }, set: navigation.setCoverAlone))
                    .disabled(navigation.state.layout != .twoUp)
                Picker("Tema", selection: $theme) {
                    ForEach(PDFTheme.allCases) { Text($0.title).tag($0) }
                }
                Menu("Girar") {
                    Button("Página atual à esquerda (⌘L)") { navigation.rotate(by: -1) }
                    Button("Página atual à direita (⇧⌘L)") { navigation.rotate(by: 1) }
                    Divider()
                    Button("Todas as páginas à esquerda (⌥⌘L)") { navigation.rotate(by: -1, allPages: true) }
                    Button("Todas as páginas à direita (⌥⇧⌘L)") { navigation.rotate(by: 1, allPages: true) }
                    Divider()
                    Button("Voltar à orientação original", action: navigation.resetRotation)
                        .disabled(navigation.state.turns.isEmpty)
                }
                if navigation.canAnnotate {
                    Menu("Marcação") {
                        ForEach(PDFMarkupKind.allCases) { kind in
                            Button("\(kind.command) seleção (⌃⌘\(kind.key.uppercased()))") { navigation.mark(kind) }
                        }
                        Button("Adicionar nota (⌃⌘N)", action: navigation.addNote)
                        Divider()
                        MarkerChoices()
                    }
                }
                Divider()
                Button("Ir para página… (⌥⌘G)", action: navigation.beginPageEntry)
                    .disabled(navigation.state.pageCount < 2)
                Button("Salvar (⌘S)", action: save)
                    .disabled(!edited)
                Button("Salvar cópia do PDF… (⌥⇧⌘S)", action: saveCopy)
                Button("Exportar página como imagem… (⇧⌘S)", action: export)
                    .disabled(navigation.details?.allowsCopying != true)
                Button("Imprimir… (⌘P)", action: navigation.printDocument)
                    .disabled(!navigation.canPrint)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 28, height: 28)
            .help("Opções do PDF")
            .accessibilityLabel("Opções do PDF")
        }

        private func fitBinding(_ fit: PDFFit) -> Binding<Bool> {
            Binding(get: { navigation.state.fit == fit }, set: { _ in navigation.fit(fit) })
        }
    }

}

/// Cor e estilo do marcador, para o menu de contexto do botão e o menu de opções.
private struct MarkerChoices: View {
    @AppStorage(PDFMarkupColor.defaultsKey) private var color = PDFMarkupColor.yellow
    @AppStorage(PDFMarkupKind.defaultsKey) private var kind = PDFMarkupKind.highlight

    var body: some View {
        Picker("Cor", selection: $color) {
            ForEach(PDFMarkupColor.allCases) { Text($0.title).tag($0) }
        }
        Picker("Estilo do marcador", selection: $kind) {
            ForEach(PDFMarkupKind.allCases) { Text($0.noun.capitalized).tag($0) }
        }
    }
}

/// Botão redondo das barras do PDF (páginas e busca).
struct PDFRoundButton: View {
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

extension View {
    /// Mesmo vidro dos controles flutuantes do `ViewerView`, onde o modificador é privado.
    @ViewBuilder
    func pdfGlass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            pdfMaterialGlass(in: shape)
        }
        #else
        pdfMaterialGlass(in: shape)
        #endif
    }

    private func pdfMaterialGlass<S: Shape>(in shape: S) -> some View {
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.stroke(Color.white.opacity(0.16), lineWidth: 0.5).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
    }
}
