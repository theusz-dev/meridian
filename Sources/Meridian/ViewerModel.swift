import AppKit
import CoreMedia
import SwiftUI
import UniformTypeIdentifiers

enum CameraAction {
    case fit, actual, closer, farther
}

struct CameraCommand {
    let id = UUID()
    let action: CameraAction
    /// Pedido feito ao trocar de arquivo, e não por quem usa o app. O leitor de PDF o ignora: um documento
    /// novo volta sozinho ao ponto onde a leitura parou, e um que continua aberto mantém o próprio ajuste.
    var opensFile = false
}

enum OpenWindowPolicy {
    case reuseEmpty, alwaysNew
    /// Numa aba nova da janela de origem.
    case newTab
}

struct PresentedImage {
    let entry: MediaEntry
    let preview: ImagePreview
}

@MainActor
final class CameraReading: ObservableObject {
    struct Value: Equatable {
        var zoom: CGFloat? = nil
        var fits = true
    }

    @Published private(set) var value = Value()

    func update(zoom: CGFloat?, fits: Bool) {
        let next = Value(zoom: zoom, fits: fits)
        let samePercentage = value.zoom.map { ($0 * 100).rounded() } == zoom.map { ($0 * 100).rounded() }
        if value.fits != fits || !samePercentage || (value.zoom == 1) != (zoom == 1) {
            value = next
        }
    }
}

@MainActor
final class ViewerModel: ObservableObject {
    weak var hostWindow: NSWindow?
    var onOpenWindows: (([URL], OpenWindowPolicy) -> Void)?

    @Published private(set) var folder: URL?
    @Published private(set) var entries: [MediaEntry] = []
    @Published private(set) var visibleEntries: [MediaEntry] = []
    @Published private(set) var current: MediaEntry?
    @Published private(set) var currentIndex: Int?
    @Published private(set) var presented: PresentedImage?
    @Published private(set) var opening = false
    @Published private(set) var previewFailed = false
    @Published private(set) var turns = 0
    @Published private(set) var cropMode = false
    @Published private(set) var cropRect = CropGeometry.initial
    @Published private(set) var cropRatio: CropRatio = .free
    @Published private(set) var saving = false
    @Published private(set) var camera = CameraCommand(action: .fit)
    @Published private(set) var isPhotoOnly = false
    @Published private(set) var notice: String?
    /// O PDF atual tem anotações ou campos preenchidos ainda não salvos numa cópia.
    @Published private(set) var isCurrentPDFEdited = false
    /// Altura da barra de título e da barra de abas, quando a janela mostra abas; o conteúdo começa abaixo delas.
    @Published private(set) var windowTopInset: CGFloat = 0
    @Published private(set) var noticeSymbol = "checkmark.circle"
    /// Modo leitura: só o arquivo na tela. A tira de arquivos e os controles não voltam com o ponteiro, até a pessoa sair.
    @Published private(set) var isReading = false
    @Published private(set) var sidebarVisible = true
    @Published private(set) var usesSidebarOverlay = false
    @Published private(set) var sidebarOverlayVisible = false
    @Published private(set) var searchRequest: UUID?
    /// Aba que a barra lateral mostra com um PDF aberto. Fotos e vídeos sempre mostram a pasta.
    @Published private(set) var pdfSidebarTab = SidebarTab(rawValue: UserDefaults.standard.string(forKey: "PDFSidebarTab") ?? "") ?? .files {
        didSet { UserDefaults.standard.set(pdfSidebarTab.rawValue, forKey: "PDFSidebarTab") }
    }
    @Published var filter = "" {
        didSet {
            if oldValue != filter && !replacingListing { applyFilter() }
        }
    }
    /// Tipo escolhido no filtro da lista. `nil` mostra todos.
    @Published var kindFilter: MediaKind? {
        didSet {
            if oldValue != kindFilter && !replacingListing { applyFilter() }
        }
    }
    /// Tipos presentes na pasta, na ordem de `MediaKind.allCases`. O filtro só aparece com mais de um.
    @Published private(set) var availableKinds: [MediaKind] = []

    /// Tratador de teclas do visualizador atual (vídeo, PDF). Recebe a tecla antes da navegação por ← e →
    /// e devolve `true` se a consumiu. O visualizador define ao aparecer e limpa ao sumir.
    var mediaKeyHandler: ((NSEvent) -> Bool)?

    let cameraReading = CameraReading()
    /// Estado compartilhado entre o visualizador de vídeo e seus controles.
    let video = VideoPlayback()
    /// Estado compartilhado entre o visualizador de PDF e seus controles.
    let pdf = PDFNavigation()
    /// Busca no texto do PDF atual.
    let pdfSearch = PDFSearch()
    var zoom: CGFloat? { cameraReading.value.zoom }
    var isFit: Bool { cameraReading.value.fits }

    var preview: ImagePreview? {
        guard let presented, presented.entry == current else { return nil }
        return presented.preview
    }

    /// Recursos do arquivo atual, ou nenhum enquanto ele carrega.
    var capabilities: MediaCapabilities? {
        preview == nil ? nil : current?.kind.capabilities
    }

    var canZoom: Bool { capabilities?.zoom == true }
    var canRotate: Bool { (capabilities?.rotate == true && !saving) || canRotatePDFPages }
    /// Num PDF, o giro vale para as páginas e só na tela.
    var canRotatePDFPages: Bool { current?.kind == .pdf && pdf.isReady }
    /// Com a pasta ainda sendo lida, a lista que chega em seguida traria o arquivo de volta.
    var canTrash: Bool { current != nil && !cropMode && !saving && !opening }
    var canCrop: Bool { capabilities?.crop == true && !saving }
    /// Num PDF, Salvar cópia exporta a página atual como imagem.
    var canSaveCopy: Bool { (capabilities?.saveCopy == true && !saving) || canExportPDFPage || canSaveVideoFrame }
    /// Num vídeo, Salvar cópia salva o quadro que está na tela.
    var canSaveVideoFrame: Bool { current?.kind == .video && video.url == current?.url && video.isLoaded && !saving }
    /// A página só sai como imagem se o PDF permitir copiar o conteúdo, como a impressão respeita a permissão de imprimir.
    var canExportPDFPage: Bool { current?.kind == .pdf && pdf.isReady && pdf.details?.allowsCopying == true && !saving }
    var canFitWindow: Bool { capabilities?.fitWindow == true && !cropMode }
    /// Recursos que só existem com um PDF aberto e pronto para leitura.
    var canFitWidth: Bool { current?.kind == .pdf && pdf.isReady }
    var canGoToPage: Bool { current?.kind == .pdf && pdf.state.pageCount > 1 }
    var canPrint: Bool { current?.kind == .pdf && pdf.canPrint }
    var canChangePDFLayout: Bool { current?.kind == .pdf && pdf.isReady }
    var canPresent: Bool { current?.kind == .pdf && pdf.isReady }

    /// Marcações e notas: com o PDF pronto e permitindo comentários.
    var canAnnotatePDF: Bool { current?.kind == .pdf && pdf.isReady && pdf.canAnnotate }
    var canMarkPDFSelection: Bool { canAnnotatePDF && pdf.hasTextSelection }
    var canSavePDFCopy: Bool { current?.kind == .pdf && pdf.isReady && !saving }
    var canSavePDF: Bool { canSavePDFCopy && isCurrentPDFEdited }

    init() {
        editsObserver = NotificationCenter.default.addObserver(forName: PDFEdits.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshEdited() }
        }
        filesObserver = NotificationCenter.default.addObserver(forName: PhotoFiles.didChange, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let url = note.object as? URL, note.userInfo?["sender"] as? ObjectIdentifier != ObjectIdentifier(self),
                      self.entries.contains(where: { $0.url == url }) else { return }
                Task { await self.reloadFile(url) }
            }
        }
    }

    private func refreshEdited() {
        let edited = current.map { $0.kind == .pdf && PDFEdits.isEdited($0.url) } ?? false
        if isCurrentPDFEdited != edited { isCurrentPDFEdited = edited }
    }

    /// Grava as marcações, as notas e os campos preenchidos no próprio arquivo. O arquivo novo só substitui o antigo
    /// depois de pronto. Se o arquivo não puder ser alterado, oferece salvar uma cópia. Devolve se gravou.
    @discardableResult
    func savePDF() -> Bool {
        guard let current, canSavePDFCopy, let window = hostWindow, window.attachedSheet == nil else { return false }
        pdf.syncForms()
        let url = current.url
        guard PDFEdits.isEdited(url) else { return false }
        let files = FileManager.default
        guard files.isWritableFile(atPath: url.path), files.isWritableFile(atPath: url.deletingLastPathComponent().path) else {
            offerPDFCopy(of: current, in: window, reason: "Você não tem permissão para alterar este arquivo ou a pasta em que ele está.")
            return false
        }
        do {
            PDFEdits.noteOwnSave(url)
            try pdf.writeCopy(to: url)
        } catch {
            offerPDFCopy(of: current, in: window, reason: error.localizedDescription)
            return false
        }
        PDFEdits.discard(url, reload: false)
        showNotice("Salvo: \(current.name)")
        return true
    }

    private func offerPDFCopy(of entry: MediaEntry, in window: NSWindow, reason: String) {
        let alert = NSAlert()
        alert.messageText = "Não foi possível salvar “\(entry.name)”"
        alert.informativeText = "\(reason) Você pode salvar uma cópia em outro lugar."
        alert.addButton(withTitle: "Salvar cópia…")
        alert.addButton(withTitle: "Cancelar")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.savePDFCopy() }
        }
    }

    /// Pede onde salvar uma cópia do PDF com as anotações e os campos preenchidos. O original não muda; depois de
    /// salvar, a janela passa a mostrar a cópia.
    func savePDFCopy() {
        guard let current, canSavePDFCopy, let window = hostWindow, window.attachedSheet == nil else { return }
        pdf.syncForms()
        let url = current.url
        let suffix = !PDFEdits.isEdited(url) ? "cópia" : PDFEdits.onlyFormsEdited(url) ? "preenchido" : "anotado"
        let panel = NSSavePanel()
        panel.title = "Salvar cópia do PDF"
        panel.message = "O arquivo original continua como está."
        panel.prompt = "Salvar cópia"
        panel.directoryURL = url.deletingLastPathComponent()
        panel.nameFieldStringValue = "\(url.deletingPathExtension().lastPathComponent) (\(suffix)).pdf"
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self, let destination = panel.url else { return }
            self.finishPDFCopy(of: current, to: destination)
        }
    }

    /// Grava a cópia e a abre. Devolve se deu certo.
    @discardableResult
    func finishPDFCopy(of entry: MediaEntry, to destination: URL) -> Bool {
        do {
            try pdf.writeCopy(to: destination)
        } catch {
            showAlert(title: "Não foi possível salvar a cópia", message: error.localizedDescription)
            return false
        }
        PDFEdits.discard(entry.url, reload: destination.standardizedFileURL != entry.url.standardizedFileURL)
        open(destination)
        showNotice("Cópia salva: \(destination.lastPathComponent)")
        return true
    }

    /// Volta o PDF atual ao que está no disco, depois de confirmar.
    func discardPDFEdits() {
        guard let current, PDFEdits.isEdited(current.url), let window = hostWindow, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Descartar as alterações em “\(current.name)”?"
        alert.informativeText = "As marcações, as notas e os campos preenchidos voltam a ser como estão no arquivo. Não é possível desfazer."
        alert.addButton(withTitle: "Descartar").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancelar")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { PDFEdits.discard(current.url) }
        }
    }

    /// Abre a apresentação do PDF, ou a encerra se já estiver aberta.
    func togglePresentation() {
        if pdf.isPresenting {
            pdf.endPresentation()
        } else if canPresent {
            pdf.present()
        }
    }
    /// ⌘F busca no texto de um PDF aberto; nos outros arquivos, filtra a lista da pasta.
    var canFind: Bool { canSearchDocument || canFilterFiles }
    var canSearchDocument: Bool { current?.kind == .pdf && pdfSearch.hasDocument }
    var canFindNext: Bool { current?.kind == .pdf && pdfSearch.hasMatches }
    var canFilterFiles: Bool { folder != nil && !cropMode }

    private var positions: [URL: Int] = [:]
    /// Giro na tela em relação ao arquivo: o que ainda não foi gravado, ou não pode ser.
    private var rotations: [URL: Int] = [:]
    /// Parte de `rotations` já entregue para gravação; sai das duas quando a foto regravada entra na tela.
    private var savingRotations: [URL: Int] = [:]
    /// Arquivos que não aceitam o giro gravado; neles o giro vale só na tela.
    private var screenOnlyRotations: Set<URL> = []
    private var rotationTask: Task<Void, Never>?
    private var filesObserver: NSObjectProtocol?
    private var watchTask: Task<Void, Never>?
    /// Muda a cada troca da lista, para descartar uma leitura da pasta que começou antes dela.
    private var listingVersion = 0
    private var folderTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var editsObserver: NSObjectProtocol?
    private var detailLimit = 0
    private var pendingDetailLimit = 0
    private var keepToolsVisible = false
    /// A barra lateral estava aberta ao entrar no modo leitura e volta ao sair.
    private var sidebarBeforeReading = false
    private var replacingListing = false
    private var browsingDirection = 1

    var isSidebarShown: Bool {
        folder != nil && !isPhotoOnly && (usesSidebarOverlay ? sidebarOverlayVisible : sidebarVisible)
    }

    /// Largura de janela a partir da qual a barra lateral de um PDF fica ao lado do documento.
    static let sidebarDockingWidth: CGFloat = 640

    /// Com um PDF, a barra lateral fica ao lado do documento em vez de cobri-lo, se a janela tiver espaço;
    /// assim um clique no documento não a fecha.
    func docksSidebar(width: CGFloat) -> Bool {
        isSidebarShown && current?.kind == .pdf && width >= Self.sidebarDockingWidth
    }

    /// Páginas e sumário do PDF atual, quando ele já está aberto para leitura.
    var pdfContents: PDFContents? {
        guard current?.kind == .pdf, let contents = pdf.contents, contents.url == current?.url else { return nil }
        return contents
    }

    /// Aba em uso. Um PDF sem sumário mostra as páginas no lugar dele.
    var sidebarTab: SidebarTab {
        guard let contents = pdfContents else { return .files }
        return pdfSidebarTab == .outline && contents.outline.isEmpty ? .pages : pdfSidebarTab
    }

    var canShowPages: Bool { folder != nil && pdfContents != nil }
    var canShowOutline: Bool { folder != nil && pdfContents?.outline.isEmpty == false }

    var canGoBack: Bool {
        guard let currentIndex else { return false }
        return !cropMode && currentIndex > 0
    }

    var canGoForward: Bool {
        guard let currentIndex else { return false }
        return !cropMode && currentIndex + 1 < visibleEntries.count
    }

    var orientedSize: CGSize {
        guard let size = preview?.pixels else { return .zero }
        return turns.isMultiple(of: 2) ? size : CGSize(width: size.height, height: size.width)
    }

    var cropPixels: CGRect {
        CropGeometry.pixelRect(cropRect, size: orientedSize, ratio: cropRatio)
    }

    var normalizedCropRatio: CGFloat? {
        let size = orientedSize
        guard let ratio = cropRatio.aspect, size.width > 0 else { return nil }
        return ratio * size.height / size.width
    }

    func chooseFolder() {
        choose(onlyFolders: true)
    }

    func chooseImage() {
        choose(onlyFolders: false)
    }

    private func choose(onlyFolders: Bool) {
        guard let window = hostWindow, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = onlyFolders ? "Abrir pasta" : "Abrir arquivos"
        panel.prompt = "Abrir"
        panel.canChooseDirectories = onlyFolders
        panel.canChooseFiles = !onlyFolders
        panel.allowsMultipleSelection = !onlyFolders
        panel.directoryURL = folder
        if !onlyFolders { panel.allowedContentTypes = MediaKind.allCases.flatMap(\.contentTypes) }
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self else { return }
            if onlyFolders {
                if let url = panel.url { self.open(url) }
            } else {
                self.onOpenWindows?(panel.urls, .reuseEmpty)
            }
        }
    }

    func openInNewWindow(_ url: URL) {
        onOpenWindows?([url], .alwaysNew)
    }

    func openInNewTab(_ url: URL) {
        onOpenWindows?([url], .newTab)
    }

    func open(_ url: URL, refreshing: Bool = false) {
        folderTask?.cancel()
        opening = true
        folderTask = Task { [weak self] in
            let inspection = Task.detached(priority: .userInitiated) {
                refreshing ? nil : ImageLibrary.inspectFile(url)
            }
            let earlyEntry = await inspection.value
            guard !Task.isCancelled else { return }
            if let earlyEntry { self?.showFileBeforeListing(earlyEntry) }
            let scan = Task.detached(priority: .userInitiated) { Result { try ImageLibrary.read(url) } }
            let result = await withTaskCancellationHandler {
                await scan.value
            } onCancel: {
                scan.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.opening = false
            switch result {
            case let .success(contents):
                let preferred = (refreshing || earlyEntry != nil) ? self.current?.url ?? contents.selection : contents.selection
                self.replaceListing(folder: contents.folder, entries: contents.entries, clearFilter: !refreshing && earlyEntry == nil)
                let entry = preferred.flatMap { self.positions[$0] }.map { self.visibleEntries[$0] }
                self.select(entry ?? self.visibleEntries.first, force: !refreshing && earlyEntry == nil)
                if earlyEntry != nil { self.prefetchNeighbors() }
                if !refreshing { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
            case let .failure(error):
                let title = earlyEntry == nil ? "Não foi possível abrir" : "Não foi possível listar a pasta"
                self.showAlert(title: title, message: error.localizedDescription)
            }
        }
    }

    private func showFileBeforeListing(_ entry: MediaEntry) {
        let folder = entry.url.deletingLastPathComponent()
        replaceListing(folder: folder, entries: [entry], clearFilter: true)
        select(entry, force: true)
    }

    private func replaceListing(folder: URL, entries: [MediaEntry], clearFilter: Bool) {
        if self.folder != folder {
            saveRotations()
            rotations.removeAll()
            screenOnlyRotations.removeAll()
            watch(folder)
        }
        listingVersion += 1
        self.folder = folder
        self.entries = entries
        let kinds = Set(entries.map(\.kind))
        availableKinds = MediaKind.allCases.filter { kinds.contains($0) }
        replacingListing = true
        if clearFilter {
            filter = ""
            clearNotice()
        }
        if clearFilter || kindFilter.map({ !kinds.contains($0) }) == true || availableKinds.count < 2 {
            kindFilter = nil
        }
        replacingListing = false
        applyFilter(selectImage: false)
    }

    func refresh() {
        if let folder { open(folder, refreshing: true) }
    }

    // MARK: Mudanças na pasta

    /// Acompanha a pasta: arquivos novos, alterados, renomeados ou apagados por outros apps entram na lista sozinhos.
    private func watch(_ folder: URL) {
        watchTask?.cancel()
        watchTask = Task { [weak self] in
            for await _ in FolderWatcher.changes(in: folder) {
                while !Task.isCancelled, await self?.updateListing() == false {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                if Task.isCancelled { return }
            }
        }
    }

    /// Mexer na lista agora atrapalharia um recorte, um painel aberto ou uma gravação.
    private var isListingBusy: Bool {
        opening || cropMode || saving || hostWindow?.attachedSheet != nil || !savingRotations.isEmpty || !unsavedRotations.isEmpty
    }

    /// Compara a pasta com a lista e aplica as diferenças, sem tirar da tela o arquivo atual. Devolve `false` se for
    /// preciso tentar de novo.
    private func updateListing() async -> Bool {
        guard let folder else { return true }
        guard !isListingBusy else { return false }
        let version = listingVersion
        let known = entries
        // A pasta pode ter sido apagada ou o disco, ejetado: a lista fica como está.
        guard let found = await Task.detached(priority: .utility, operation: { () -> [MediaEntry]? in
            guard let found = try? ImageLibrary.read(folder).entries else { return nil }
            // Arquivos abertos por nome, ocultos ou de extensão desconhecida, não aparecem na leitura da pasta.
            let names = Set(found.map(\.url))
            let extra = known.filter { !names.contains($0.url) && FileManager.default.fileExists(atPath: $0.url.path) }
            return extra.isEmpty ? found : (found + extra).sorted(by: ImageLibrary.naturalOrder)
        }).value else { return true }
        guard version == listingVersion, !isListingBusy else { return false }
        guard found != entries else { return true }

        var replacement: PresentedImage?
        if let current, let fresh = found.first(where: { $0.url == current.url }) {
            if fresh != current {
                let size = presented.map { max($0.preview.image.width, $0.preview.image.height) } ?? 0
                let preview = await ImageCache.shared.detail(for: fresh, maxPixel: max(size, ImageCache.previewLimit))
                guard version == listingVersion, !isListingBusy, self.current == current else { return false }
                replacement = preview.map { PresentedImage(entry: fresh, preview: $0) }
            }
        } else if let current {
            // Muitos programas apagam o arquivo e o criam de novo ao salvar; espera um pouco antes de sair dele.
            try? await Task.sleep(for: .milliseconds(600))
            guard version == listingVersion, !isListingBusy, self.current == current,
                  !FileManager.default.fileExists(atPath: current.url.path) else { return false }
        }

        let neighbor = currentNeighbor(in: found)
        if let replacement { show(replacement) }
        replaceListing(folder: folder, entries: found, clearFilter: false)
        if current == nil || !found.contains(where: { $0.url == current?.url }) {
            select(neighbor.flatMap { positions[$0] }.map { visibleEntries[$0] } ?? visibleEntries.first)
        } else {
            prefetchNeighbors()
        }
        return true
    }

    /// O arquivo visível mais próximo do atual, primeiro para a frente e depois para trás, que continua em `found`.
    private func currentNeighbor(in found: [MediaEntry]) -> URL? {
        guard let currentIndex else { return nil }
        let remaining = Set(found.map(\.url))
        let following = visibleEntries[(currentIndex + 1)...].first { remaining.contains($0.url) }
        return (following ?? visibleEntries[..<currentIndex].last { remaining.contains($0.url) })?.url
    }

    /// Põe na tela uma versão nova do arquivo atual, sem recomeçar a visualização.
    private func show(_ replacement: PresentedImage) {
        detailTask?.cancel()
        previewTask?.cancel()
        detailLimit = max(replacement.preview.image.width, replacement.preview.image.height)
        pendingDetailLimit = 0
        previewFailed = false
        current = replacement.entry
        presented = replacement
        turns = rotations[replacement.entry.url] ?? 0
    }

    private func applyFilter(selectImage: Bool = true) {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        visibleEntries = entries.filter { entry in
            (kindFilter == nil || entry.kind == kindFilter)
                && (query.isEmpty || entry.name.localizedStandardContains(query))
        }
        positions = Dictionary(uniqueKeysWithValues: visibleEntries.enumerated().map { ($0.element.url, $0.offset) })
        currentIndex = current.flatMap { positions[$0.url] }
        if selectImage && currentIndex == nil { select(visibleEntries.first) }
    }

    /// ⌘F: busca no texto do PDF aberto ou, nos outros arquivos, filtra a lista da pasta.
    func find() {
        if canSearchDocument {
            pdfSearch.open()
        } else {
            showSearch()
        }
    }

    /// Abre a lista da pasta com o cursor no filtro por nome.
    func showSearch() {
        guard canFilterFiles else { return }
        if isPhotoOnly { revealTools() }
        if pdfContents != nil { pdfSidebarTab = .files }
        if usesSidebarOverlay {
            sidebarOverlayVisible = true
        } else {
            sidebarVisible = true
        }
        searchRequest = UUID()
    }

    func finishSearchRequest() {
        searchRequest = nil
    }

    func toggleSidebar() {
        guard folder != nil else { return }
        setSidebarShown(!isSidebarShown)
    }

    /// ⌥⌘2 e ⌥⌘3 num PDF: mostra a aba pedida ou, se ela já estiver à vista, fecha a barra lateral.
    func toggleSidebar(_ tab: SidebarTab) {
        guard folder != nil, pdfContents != nil else { return }
        if isSidebarShown && sidebarTab == tab {
            setSidebarShown(false)
        } else {
            pdfSidebarTab = tab
            setSidebarShown(true)
        }
    }

    /// Clique numa aba da barra lateral.
    func chooseSidebarTab(_ tab: SidebarTab) {
        if pdfContents != nil { pdfSidebarTab = tab }
    }

    private func setSidebarShown(_ shown: Bool) {
        if isPhotoOnly { revealTools() }
        if usesSidebarOverlay {
            sidebarOverlayVisible = shown
        } else {
            sidebarVisible = shown
        }
    }

    func setSidebarOverlay(_ usesOverlay: Bool) {
        guard usesSidebarOverlay != usesOverlay else { return }
        usesSidebarOverlay = usesOverlay
        closeSidebarOverlay()
    }

    func closeSidebarOverlay() {
        if sidebarOverlayVisible { sidebarOverlayVisible = false }
    }

    var canRead: Bool { current != nil && !cropMode }

    func toggleReading() {
        setReading(!isReading)
    }

    /// No modo leitura de um PDF, ← e → passam as páginas em vez de trocar de arquivo. Devolve se passou.
    func turnPDFPage(forward: Bool) -> Bool {
        guard isReading, current?.kind == .pdf, pdf.state.pageCount > 0 else { return false }
        if forward { pdf.nextPage() } else { pdf.previousPage() }
        return true
    }

    func setReading(_ reading: Bool) {
        guard reading != isReading, !reading || canRead else { return }
        if reading {
            sidebarBeforeReading = isSidebarShown
            showSidebar(false)
            isReading = true
            showNotice(Self.readingNotice, symbol: "eyeglasses")
        } else {
            isReading = false
            if notice == Self.readingNotice { clearNotice() }
            if sidebarBeforeReading && !isSidebarShown { showSidebar(true) }
            sidebarBeforeReading = false
        }
    }

    private static let readingNotice = "Modo leitura. Esc ou ⌥⌘R para sair"

    private func showSidebar(_ shown: Bool) {
        if usesSidebarOverlay {
            sidebarOverlayVisible = shown
        } else {
            sidebarVisible = shown
        }
    }

    private func revealTools() {
        keepToolsVisible = true
        isPhotoOnly = false
    }

    func select(_ entry: MediaEntry?, force: Bool = false) {
        guard force || current != entry else { return }
        if current?.url != entry?.url { saveRotations() }
        stopCrop()
        if entry == nil { setReading(false) }
        if entry?.kind != .pdf { pdfSearch.close(returnFocus: false) }
        previewTask?.cancel()
        detailTask?.cancel()
        prefetchTask?.cancel()
        current = entry
        refreshEdited()
        currentIndex = entry.flatMap { positions[$0.url] }
        turns = entry.flatMap { rotations[$0.url] } ?? 0
        previewFailed = false
        detailLimit = 0
        pendingDetailLimit = 0
        cameraReading.update(zoom: nil, fits: true)
        setCamera(.fit, opensFile: true)
        guard let entry else {
            presented = nil
            return
        }
        if let cached = ImageCache.shared.existingPreview(for: entry) {
            presented = PresentedImage(entry: entry, preview: cached)
        } else if presented?.entry != entry {
            previewTask = Task { [weak self] in
                let preview = await ImageCache.shared.preview(for: entry)
                guard let self, !Task.isCancelled, self.current == entry else { return }
                self.presented = preview.map { PresentedImage(entry: entry, preview: $0) }
                self.previewFailed = preview == nil
            }
        }
        prefetchNeighbors()
    }

    func move(_ offset: Int) {
        guard let currentIndex, !cropMode, visibleEntries.indices.contains(currentIndex + offset) else { return }
        browsingDirection = offset >= 0 ? 1 : -1
        select(visibleEntries[currentIndex + offset])
    }

    private func prefetchNeighbors() {
        guard let currentIndex else { return }
        let neighbors = [currentIndex + browsingDirection, currentIndex + 2 * browsingDirection, currentIndex - browsingDirection]
            .filter { visibleEntries.indices.contains($0) }.map { visibleEntries[$0] }
        prefetchTask?.cancel()
        prefetchTask = Task(priority: .utility) {
            for neighbor in neighbors {
                guard !Task.isCancelled else { return }
                _ = await ImageCache.shared.preview(for: neighbor, prefetch: true)
            }
        }
    }

    func cameraChanged(zoom: CGFloat, fits: Bool, fillsWindow: Bool = false, desiredPixels: Int, entry: URL) {
        guard entry == current?.url, current?.kind == .image, let preview else { return }
        cameraReading.update(zoom: zoom, fits: fits)
        if !fillsWindow { keepToolsVisible = false }
        let photoOnly = !fits && fillsWindow && !cropMode && !keepToolsVisible
        if isPhotoOnly != photoOnly { isPhotoOnly = photoOnly }
        let original = Int(max(preview.pixels.width, preview.pixels.height))
        let needed = min(desiredPixels, original)
        let available = max(preview.image.width, preview.image.height)
        guard needed > available + 32, needed > detailLimit, needed > pendingDetailLimit else { return }
        let tier = min(original, [2048, 3072, 4608, 6144].first { $0 >= needed } ?? 6144)
        guard tier > available, tier > pendingDetailLimit else { return }
        detailTask?.cancel()
        pendingDetailLimit = tier
        guard let current else { return }
        detailTask = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            let detail = await ImageCache.shared.detail(for: current, maxPixel: tier)
            guard let self, !Task.isCancelled, self.current == current else { return }
            self.pendingDetailLimit = 0
            self.detailLimit = tier
            if let detail { self.presented = PresentedImage(entry: current, preview: detail) }
        }
    }

    func changeCamera(_ action: CameraAction) {
        setCamera(action, opensFile: false)
    }

    private func setCamera(_ action: CameraAction, opensFile: Bool) {
        if action == .fit {
            keepToolsVisible = false
            if isPhotoOnly { isPhotoOnly = false }
        }
        camera = CameraCommand(action: action, opensFile: opensFile)
    }

    func rotate(_ delta: Int) {
        if canRotatePDFPages {
            pdf.rotate(by: delta)
            return
        }
        guard canRotate, let current, hostWindow?.attachedSheet == nil else { return }
        turns = (turns + delta + 4) % 4
        rotations[current.url] = turns
        if cropMode {
            cropRect = CropGeometry.initial
            setRatio(cropRatio)
        }
        changeCamera(.fit)
        scheduleRotationSave()
    }

    /// Espera os cliques seguidos terminarem para gravar o giro uma vez só.
    private func scheduleRotationSave() {
        rotationTask?.cancel()
        rotationTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            // A lista da pasta, se ainda estiver sendo lida, chegaria depois com os dados do arquivo antigo.
            while !Task.isCancelled, self?.opening == true { try? await Task.sleep(for: .milliseconds(50)) }
            if !Task.isCancelled { self?.saveRotations() }
        }
    }

    /// Giros que ainda não foram gravados nem entregues para gravação.
    private var unsavedRotations: [URL: Int] {
        rotations.filter { url, turns in turns != 0 && savingRotations[url] == nil && !screenOnlyRotations.contains(url) }
    }

    private func saveRotations() {
        rotationTask?.cancel()
        for (url, turns) in unsavedRotations {
            savingRotations[url] = turns
            PhotoFiles.rotate(url, turns: turns) { result in
                Task { await self.rotationSaved(url, turns: turns, result: result) }
            }
        }
    }

    private func rotationSaved(_ url: URL, turns saved: Int, result: Result<Void, Error>) async {
        switch result {
        case .success:
            announceChange(url)
            await reloadFile(url, savedTurns: saved)
            savingRotations[url] = nil
            // Mais cliques chegaram durante a gravação.
            if unsavedRotations[url] != nil { scheduleRotationSave() }
        case let .failure(error):
            savingRotations[url] = nil
            guard rotations[url] != nil else { return }
            screenOnlyRotations.insert(url)
            guard current?.url == url else { return }
            let reason = error as? PhotoFiles.RewriteError ?? .failed
            showNotice("Giro só na tela: \(reason.localizedDescription)", symbol: "exclamationmark.triangle")
        }
    }

    /// Grava na hora os giros pendentes, antes de a janela fechar ou o app encerrar.
    func finishRotations() {
        rotationTask?.cancel()
        for (url, total) in rotations where !screenOnlyRotations.contains(url) {
            let turns = (total - (savingRotations[url] ?? 0) + 4) % 4
            if turns != 0 {
                PhotoFiles.rotateNow(url, turns: turns)
                announceChange(url)
            }
        }
        rotations.removeAll()
        PhotoFiles.waitForPendingChanges()
    }

    private func announceChange(_ url: URL) {
        NotificationCenter.default.post(name: PhotoFiles.didChange, object: url, userInfo: ["sender": ObjectIdentifier(self)])
    }

    /// Troca o arquivo da lista pela versão do disco, ou o retira se ele não existe mais. A foto regravada entra na
    /// tela junto com o desconto do giro que ela já traz, para nada se mexer.
    private func reloadFile(_ url: URL, savedTurns: Int = 0) async {
        guard let fresh = await Task.detached(priority: .userInitiated, operation: { ImageLibrary.inspectFile(url) }).value else {
            removeFile(url)
            return
        }
        var preview: ImagePreview?
        if current?.url == url, fresh.kind == .image {
            let size = presented.map { max($0.preview.image.width, $0.preview.image.height) } ?? 0
            preview = await ImageCache.shared.detail(for: fresh, maxPixel: max(size, ImageCache.previewLimit))
        }
        if let total = rotations[url] { rotations[url] = (total - savedTurns + 4) % 4 }
        guard let folder, entries.contains(where: { $0.url == url }) else { return }
        let isCurrent = current?.url == url
        if isCurrent, let preview {
            show(PresentedImage(entry: fresh, preview: preview))
        }
        replaceListing(folder: folder, entries: entries.map { $0.url == url ? fresh : $0 }, clearFilter: false)
        // Sem a imagem pronta (a pessoa voltou a este arquivo nesse meio-tempo), carrega pelo caminho normal.
        if isCurrent, preview == nil { select(fresh, force: true) }
    }

    /// Move o arquivo para o Lixo, de onde pode ser recuperado, e mostra o seguinte.
    func moveToTrash(_ entry: MediaEntry? = nil) {
        guard canTrash, let entry = entry ?? current, let window = hostWindow, window.attachedSheet == nil else { return }
        if entry.kind == .pdf, entry == current { pdf.syncForms() }
        let losesEdits = entry.kind == .pdf && PDFEdits.isEdited(entry.url)
        guard losesEdits || !UserDefaults.standard.bool(forKey: Self.trashWithoutAskingKey) else {
            trash(entry)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Mover “\(entry.name)” para o Lixo?"
        alert.informativeText = losesEdits
            ? "As alterações não salvas neste PDF serão perdidas. O arquivo pode ser recuperado no Lixo."
            : "Você pode recuperar o arquivo no Lixo."
        alert.addButton(withTitle: "Mover para o Lixo")
        alert.addButton(withTitle: "Cancelar")
        if !losesEdits {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Não perguntar novamente"
        }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: Self.trashWithoutAskingKey) }
            self?.trash(entry)
        }
    }

    private static let trashWithoutAskingKey = "TrashWithoutAsking"

    private func trash(_ entry: MediaEntry) {
        let url = entry.url
        Task {
            switch await PhotoFiles.moveToTrash(url) {
            case .success:
                rotations[url] = nil
                PDFEdits.discard(url, reload: false)
                removeFile(url)
                showNotice("Movido para o Lixo: \(entry.name)", symbol: "trash")
                announceChange(url)
            case let .failure(error):
                showAlert(title: "Não foi possível mover “\(entry.name)” para o Lixo", message: error.localizedDescription)
            }
        }
    }

    /// Retira o arquivo da lista. Se era o atual, passa ao seguinte ou, no fim da lista, ao anterior.
    private func removeFile(_ url: URL) {
        guard let folder else { return }
        let index = positions[url]
        let neighbor = index.flatMap { index in
            [index + 1, index - 1].first { visibleEntries.indices.contains($0) }.map { visibleEntries[$0].url }
        }
        replaceListing(folder: folder, entries: entries.filter { $0.url != url }, clearFilter: false)
        guard current?.url == url else { return }
        select(neighbor.flatMap { positions[$0] }.map { visibleEntries[$0] } ?? visibleEntries.first)
    }

    /// Gira todas as páginas de um PDF; numa foto, gira a foto.
    func rotateAll(_ delta: Int) {
        if canRotatePDFPages {
            pdf.rotate(by: delta, allPages: true)
        } else {
            rotate(delta)
        }
    }

    func startCrop() {
        guard canCrop, !cropMode else { return }
        // O recorte precisa dos controles dele.
        setReading(false)
        closeSidebarOverlay()
        cropRect = CropGeometry.initial
        cropRatio = .free
        cropMode = true
        changeCamera(.fit)
    }

    func stopCrop() {
        if cropMode { cropMode = false }
    }

    func setRatio(_ ratio: CropRatio) {
        cropRatio = ratio
        if let normalizedCropRatio { cropRect = CropGeometry.fitting(CropGeometry.initial, ratio: normalizedCropRatio) }
    }

    func updateCrop(_ rect: CGRect) {
        if cropMode && !saving { cropRect = rect }
    }

    func resetCrop() {
        cropRect = CropGeometry.initial
        setRatio(cropRatio)
    }

    func saveCopy() {
        if current?.kind == .pdf {
            exportPDFPage()
            return
        }
        if current?.kind == .video {
            saveVideoFrame()
            return
        }
        guard let current, canSaveCopy, let window = hostWindow,
              window.attachedSheet == nil else { return }
        let rect = cropMode ? cropRect : CropGeometry.full
        let ratio: CropRatio = cropMode ? cropRatio : .free
        saveRotations()
        let panel = NSSavePanel()
        panel.title = cropMode ? "Salvar recorte" : "Salvar cópia"
        panel.prompt = "Salvar cópia"
        panel.directoryURL = current.url.deletingLastPathComponent()
        let suffix = cropMode ? "recorte" : "cópia"
        panel.nameFieldStringValue = "\(current.url.deletingPathExtension().lastPathComponent) – \(suffix).png"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        let formatController = addFormatPicker(to: panel)

        panel.beginSheetModal(for: window) { [weak self, formatController] result in
            guard result == .OK, let self, let destination = panel.url else { return }
            let format = formatController.format
            self.saving = true
            Task {
                // Um giro em gravação já pode estar no arquivo; espera para não o aplicar duas vezes.
                while self.savingRotations[current.url] != nil { try? await Task.sleep(for: .milliseconds(20)) }
                let turns = self.rotations[current.url] ?? 0
                let result = await Task.detached(priority: .userInitiated) {
                    Result { try ImageLibrary.writeCopy(source: current.url, destination: destination, turns: turns,
                                                       rect: rect, ratio: ratio, format: format) }
                }.value
                self.saving = false
                guard self.hostWindow != nil else { return }
                switch result {
                case .success:
                    if self.current?.url == current.url { self.stopCrop() }
                    self.showNotice("Cópia salva: \(destination.lastPathComponent)")
                    self.refresh()
                case let .failure(error):
                    self.showAlert(title: "Não foi possível salvar", message: error.localizedDescription)
                }
            }
        }
    }

    /// O recorte pode substituir a foto original, se o formato dela puder ser regravado.
    var canReplaceOriginal: Bool {
        guard cropMode, !saving, !cropPixels.isEmpty, let current, let preview else { return false }
        return PhotoFiles.canRewrite(current, preview: preview)
    }

    /// Grava o recorte por cima do arquivo original, depois de confirmar.
    func replaceOriginal() {
        guard canReplaceOriginal, let current, let window = hostWindow, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Substituir “\(current.name)” pelo recorte?"
        alert.informativeText = "O que ficou fora do recorte será apagado do arquivo. Não é possível desfazer. Para manter o original, use Salvar cópia."
        alert.addButton(withTitle: "Substituir").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancelar")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            Task { await self.writeCropOverOriginal() }
        }
    }

    private func writeCropOverOriginal() async {
        guard canReplaceOriginal, let current else { return }
        let url = current.url, rect = cropRect, ratio = cropRatio
        saving = true
        saveRotations()
        // Um giro em gravação já pode estar no arquivo; espera para não o aplicar duas vezes.
        while savingRotations[url] != nil { try? await Task.sleep(for: .milliseconds(20)) }
        let turns = rotations[url] ?? 0
        let result = await PhotoFiles.crop(url, turns: turns, rect: rect, ratio: ratio)
        switch result {
        case .success:
            announceChange(url)
            await reloadFile(url, savedTurns: turns)
            if self.current?.url == url {
                stopCrop()
                changeCamera(.fit)
            }
            showNotice("Recorte salvo: \(current.name)")
        case let .failure(error):
            let reason = (error as? PhotoFiles.RewriteError)?.localizedDescription
            showAlert(title: "Não foi possível substituir “\(current.name)”",
                      message: reason.map { "\($0.prefix(1).uppercased())\($0.dropFirst()). Use Salvar cópia." } ?? error.localizedDescription)
        }
        saving = false
    }

    private func addFormatPicker(to panel: NSSavePanel, selected: CopyFormat = .png) -> SaveFormatController {
        let accessory = NSStackView()
        accessory.orientation = .horizontal
        accessory.spacing = 8
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        accessory.addArrangedSubview(NSTextField(labelWithString: "Formato"))
        let picker = NSPopUpButton()
        picker.addItems(withTitles: CopyFormat.allCases.map(\.rawValue))
        picker.selectItem(withTitle: selected.rawValue)
        accessory.addArrangedSubview(picker)
        let controller = SaveFormatController(panel: panel, picker: picker)
        picker.target = controller
        picker.action = #selector(SaveFormatController.changeFormat)
        controller.changeFormat()
        panel.accessoryView = accessory
        return controller
    }

    /// Nome do comando ⇧⌘S para cada tipo de arquivo.
    static func saveCopyTitle(for kind: MediaKind?) -> String {
        switch kind {
        case .pdf: "Exportar página como imagem…"
        case .video: "Salvar quadro como imagem…"
        default: "Salvar cópia…"
        }
    }

    private static let videoFrameFormatKey = "VideoFrameFormat"

    /// Pede onde salvar o quadro que está na tela. O vídeo pausa enquanto o painel está aberto e depois continua.
    func saveVideoFrame() {
        guard let current, canSaveVideoFrame, let window = hostWindow, window.attachedSheet == nil else { return }
        let wasPlaying = video.isPlaying
        if wasPlaying { video.togglePlay() }
        let time = video.frameTime
        let panel = NSSavePanel()
        panel.title = "Salvar quadro como imagem"
        panel.prompt = "Salvar"
        panel.directoryURL = current.url.deletingLastPathComponent()
        let stem = current.url.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(stem) – quadro \(VideoFrameExport.timeLabel(time)).png"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let saved = UserDefaults.standard.string(forKey: Self.videoFrameFormatKey).flatMap(CopyFormat.init(rawValue:))
        let formatController = addFormatPicker(to: panel, selected: saved ?? .png)
        panel.beginSheetModal(for: window) { [weak self, formatController] result in
            guard let self else { return }
            if wasPlaying, self.video.url == current.url, !self.video.isPlaying { self.video.togglePlay() }
            guard result == .OK, let destination = panel.url else { return }
            let format = formatController.format
            UserDefaults.standard.set(format.rawValue, forKey: Self.videoFrameFormatKey)
            Task { await self.writeVideoFrame(of: current, at: time, format: format, to: destination) }
        }
    }

    /// Lê o quadro do arquivo e o grava, fora da thread principal. Devolve se deu certo.
    @discardableResult
    func writeVideoFrame(of entry: MediaEntry, at time: CMTime, format: CopyFormat, to destination: URL) async -> Bool {
        saving = true
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
            do {
                try await VideoFrameExport.write(entry.url, at: time, format: format, to: destination)
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        saving = false
        guard hostWindow != nil else { return false }
        switch result {
        case .success:
            showNotice("Quadro salvo: \(destination.lastPathComponent)")
            refresh()
            return true
        case let .failure(error):
            showAlert(title: "Não foi possível salvar o quadro", message: error.localizedDescription)
            return false
        }
    }

    private static let exportFormatKey = "PDFExportFormat"
    private static let exportResolutionKey = "PDFExportResolution"

    /// Pede onde salvar a página atual do PDF como imagem, com o formato e a resolução.
    func exportPDFPage() {
        guard let current, canExportPDFPage, let window = hostWindow, window.attachedSheet == nil else { return }
        let index = max(pdf.state.page - 1, 0)
        let turns = pdf.state.turns.turns(of: index)
        let pageSize = pdf.state.pageSize
        let panel = NSSavePanel()
        panel.title = "Exportar página como imagem"
        panel.prompt = "Exportar"
        panel.directoryURL = current.url.deletingLastPathComponent()
        panel.nameFieldStringValue = "\(current.url.deletingPathExtension().lastPathComponent) – página \(index + 1).png"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        let defaults = UserDefaults.standard
        let formatPicker = NSPopUpButton()
        formatPicker.addItems(withTitles: CopyFormat.allCases.map(\.rawValue))
        formatPicker.selectItem(withTitle: defaults.string(forKey: Self.exportFormatKey) ?? CopyFormat.png.rawValue)
        let resolutionPicker = NSPopUpButton()
        let locale = Locale(identifier: "pt_BR")
        for resolution in PDFPageExport.resolutions {
            let pixels = PDFPageExport.pixelSize(pageSize: pageSize, resolution: resolution)
            let size = "\(Int(pixels.width).formatted(.number.locale(locale))) × \(Int(pixels.height).formatted(.number.locale(locale)))"
            resolutionPicker.addItem(withTitle: "\(resolution) ppp · \(size) pixels")
            resolutionPicker.lastItem?.tag = resolution
        }
        let saved = defaults.integer(forKey: Self.exportResolutionKey)
        resolutionPicker.selectItem(withTag: PDFPageExport.resolutions.contains(saved) ? saved : PDFPageExport.defaultResolution)
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Formato:"), formatPicker],
                                      [NSTextField(labelWithString: "Resolução:"), resolutionPicker]])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        let accessory = NSStackView(views: [grid])
        accessory.edgeInsets = NSEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
        let formatController = SaveFormatController(panel: panel, picker: formatPicker)
        formatPicker.target = formatController
        formatPicker.action = #selector(SaveFormatController.changeFormat)
        formatController.changeFormat()
        panel.accessoryView = accessory

        panel.beginSheetModal(for: window) { [weak self, formatController] result in
            guard result == .OK, let self, let destination = panel.url else { return }
            let format = formatController.format
            let resolution = resolutionPicker.selectedTag()
            defaults.set(format.rawValue, forKey: Self.exportFormatKey)
            defaults.set(resolution, forKey: Self.exportResolutionKey)
            Task { await self.writePDFPage(index, turns: turns, of: current, resolution: resolution, format: format, to: destination) }
        }
    }

    /// Desenha a página (contada a partir de 0) e a grava, fora da thread principal. Devolve se deu certo.
    @discardableResult
    func writePDFPage(_ index: Int, turns: Int, of entry: MediaEntry, resolution: Int, format: CopyFormat,
                      to destination: URL) async -> Bool {
        saving = true
        let url = entry.url
        let password = PDFPasswords.password(for: url)
        let result = await Task.detached(priority: .userInitiated) {
            Result { try PDFPageExport.write(url, password: password, page: index, turns: turns, resolution: resolution,
                                             format: format, to: destination) }
        }.value
        saving = false
        guard hostWindow != nil else { return false }
        switch result {
        case .success:
            showNotice("Página exportada")
            refresh()
            return true
        case let .failure(error):
            showAlert(title: "Não foi possível exportar a página", message: error.localizedDescription)
            return false
        }
    }

    /// Redimensiona a janela para a proporção do arquivo, mantendo uma área parecida com a atual.
    func fitWindowToImage() {
        guard let window = hostWindow, canFitWindow, !window.styleMask.contains(.fullScreen),
              let screen = window.screen ?? NSScreen.main else { return }
        let pixels = orientedSize
        guard pixels.width > 0, pixels.height > 0 else { return }
        let aspect = pixels.width / pixels.height
        let current = window.contentRect(forFrameRect: window.frame).size
        var width = (current.width * current.height * aspect).squareRoot()
        var height = width / aspect

        // Fotos e vídeos medem em pixels; o PDF já informa o tamanho da página em pontos.
        let backing = self.current?.kind == .pdf ? 1 : window.backingScaleFactor
        if width > pixels.width / backing {
            width = pixels.width / backing
            height = pixels.height / backing
        }
        let visible = screen.visibleFrame.insetBy(dx: 16, dy: 16)
        let maxContent = window.contentRect(forFrameRect: visible).size
        let shrink = min(1, maxContent.width / width, maxContent.height / height)
        width *= shrink
        height *= shrink
        let minimum = window.contentMinSize
        if width < minimum.width {
            width = minimum.width
            height = width / aspect
        }
        if height < minimum.height {
            height = minimum.height
            width = min(height * aspect, maxContent.width)
        }

        var frame = window.frameRect(forContentRect: CGRect(x: 0, y: 0, width: width.rounded(), height: height.rounded()))
        frame.origin.x = window.frame.midX - frame.width / 2
        frame.origin.y = window.frame.maxY - frame.height
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        changeCamera(.fit)
        window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    func reveal() {
        if let url = current?.url ?? folder { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        var received = Array<URL?>(repeating: nil, count: fileProviders.count)
        var outstanding = fileProviders.count
        for (index, provider) in fileProviders.enumerated() {
            _ = provider.loadObject(ofClass: NSURL.self) { [weak self] item, _ in
                let url = item as? URL
                Task { @MainActor in
                    received[index] = url
                    outstanding -= 1
                    if outstanding == 0 { self?.openDroppedFiles(received.compactMap { $0 }) }
                }
            }
        }
        return true
    }

    private func openDroppedFiles(_ urls: [URL]) {
        guard hostWindow != nil, let first = urls.first else { return }
        if urls.count == 1 {
            open(first)
        } else {
            onOpenWindows?(urls, .reuseEmpty)
        }
    }

    func setWindowTopInset(_ inset: CGFloat) {
        if windowTopInset != inset { windowTopInset = inset }
    }

    func detachWindow() {
        finishRotations()
        hostWindow = nil
        onOpenWindows = nil
        watchTask?.cancel()
        folderTask?.cancel()
        previewTask?.cancel()
        detailTask?.cancel()
        prefetchTask?.cancel()
        noticeTask?.cancel()
        mediaKeyHandler = nil
        if let editsObserver { NotificationCenter.default.removeObserver(editsObserver) }
        editsObserver = nil
        if let filesObserver { NotificationCenter.default.removeObserver(filesObserver) }
        filesObserver = nil
    }

    /// O PDF atual mudou no disco e foi aberto de novo.
    func pdfDidReload() {
        showNotice("PDF recarregado")
    }

    private func showNotice(_ message: String, symbol: String = "checkmark.circle") {
        clearNotice()
        noticeSymbol = symbol
        notice = message
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    private func clearNotice() {
        noticeTask?.cancel()
        notice = nil
    }

    private func showAlert(title: String, message: String) {
        guard let window = hostWindow else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.beginSheetModal(for: window)
    }
}

@MainActor
private final class SaveFormatController: NSObject {
    private weak var panel: NSSavePanel?
    private weak var picker: NSPopUpButton?

    var format: CopyFormat {
        guard let title = picker?.titleOfSelectedItem else { return .png }
        return CopyFormat(rawValue: title) ?? .png
    }

    init(panel: NSSavePanel, picker: NSPopUpButton) {
        self.panel = panel
        self.picker = picker
    }

    @objc func changeFormat() {
        guard let panel else { return }
        let name = panel.nameFieldStringValue as NSString
        let stem = ["png", "jpg", "jpeg"].contains(name.pathExtension.lowercased()) ? name.deletingPathExtension : name as String
        panel.allowedContentTypes = [format.type]
        if let ext = format.type.preferredFilenameExtension {
            panel.nameFieldStringValue = "\(stem).\(ext)"
        }
    }
}

/// Abas da barra lateral: a pasta, as páginas do PDF e o sumário do PDF.
enum SidebarTab: String {
    case files, pages, outline

    var title: String {
        switch self {
        case .files: "Pasta"
        case .pages: "Páginas"
        case .outline: "Sumário"
        }
    }
}
