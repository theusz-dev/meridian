import AppKit
import PDFKit
import SwiftUI

/// `PDFView` com rolagem contínua, integrado à câmera, ao leitor de zoom e às teclas do Meridian.
struct PDFCanvas: NSViewRepresentable {
    @ObservedObject var model: ViewerModel
    let entry: MediaEntry
    let document: PDFDocument
    /// O documento só abriu depois de receber a senha.
    let needsPassword: Bool
    let isCurrent: Bool
    let theme: PDFTheme

    func makeCoordinator() -> PDFReader { PDFReader() }

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        context.coordinator.attach(view, document: document, model: model, entry: entry.url, needsPassword: needsPassword)
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        context.coordinator.replace(document, needsPassword: needsPassword)
        context.coordinator.apply(theme)
        context.coordinator.update(isCurrent: isCurrent, command: model.camera)
    }

    static func dismantleNSView(_ view: ReaderView, coordinator: PDFReader) {
        coordinator.detach()
    }

    /// Avisa quando o tamanho muda, para o ajuste à janela acompanhar o redimensionamento, e quando o
    /// documento salta para outro ponto (um link, o sumário, uma miniatura, Ir para página), para o Voltar.
    final class ReaderView: PDFView {
        var onResize: (() -> Void)?
        /// Ponto de leitura atual, lido antes de cada salto.
        var locate: (() -> PDFLocation?)?
        /// Recebe o ponto de onde o salto partiu; quem recebe decide se o documento andou o bastante para lembrar.
        var onJump: ((PDFLocation) -> Void)?
        /// Clique antes do PDFView; devolve `true` se o tratou, como ao abrir uma nota.
        var onPointerDown: ((NSEvent) -> Bool)?
        /// O botão do mouse subiu: uma seleção de texto pode ter terminado, ou um campo de formulário, mudado.
        var onPointerUp: (() -> Void)?
        /// Itens que vão no topo do menu de contexto.
        var contextItems: ((NSEvent) -> [NSMenuItem])?
        private var jumpDepth = 0
        private var pointerIsDown = false

        override func mouseDown(with event: NSEvent) {
            if onPointerDown?(event) == true { return }
            pointerIsDown = true
            super.mouseDown(with: event)
            // O PDFView pode acompanhar o arrasto da seleção dentro do próprio mouseDown e engolir o mouseUp.
            if NSEvent.pressedMouseButtons & 1 == 0 { pointerFinished() }
        }

        override func mouseUp(with event: NSEvent) {
            super.mouseUp(with: event)
            pointerFinished()
        }

        private func pointerFinished() {
            guard pointerIsDown else { return }
            pointerIsDown = false
            onPointerUp?()
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            // Os itens são calculados antes de o PDFView mexer na seleção.
            let items = contextItems?(event) ?? []
            let menu = super.menu(for: event) ?? NSMenu()
            guard !items.isEmpty else { return menu }
            if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
            for item in items.reversed() { menu.insertItem(item, at: 0) }
            return menu
        }

        override func setFrameSize(_ newSize: NSSize) {
            let changed = newSize != frame.size
            super.setFrameSize(newSize)
            if changed { onResize?() }
        }

        // Um clique num link passa por `perform`, que chama `go(to:)`; só o salto de fora conta.
        override func perform(_ action: PDFAction) { jump { super.perform(action) } }
        override func go(to destination: PDFDestination) { jump { super.go(to: destination) } }
        override func go(to page: PDFPage) { jump { super.go(to: page) } }
        override func go(to rect: CGRect, on page: PDFPage) { jump { super.go(to: rect, on: page) } }

        /// Move o documento sem entrar no histórico, como Voltar e Avançar fazem.
        func withoutHistory(_ move: () -> Void) {
            jumpDepth += 1
            move()
            jumpDepth -= 1
        }

        private func jump(_ move: () -> Void) {
            jumpDepth += 1
            let origin = jumpDepth == 1 ? locate?() : nil
            move()
            jumpDepth -= 1
            if let origin { onJump?(origin) }
        }
    }
}

/// Ponto de leitura: a página, a partir de 0, e o ponto dela no canto superior esquerdo da área visível.
struct PDFLocation: Equatable {
    let page: Int
    let point: CGPoint
}

/// Liga um `PDFView` ao `ViewerModel`: câmera, leitura do zoom, navegação por páginas, teclado,
/// impressão e a posição de leitura guardada entre uma abertura e outra.
@MainActor
final class PDFReader: NSObject {
    private static let zoomStep: CGFloat = 1.3
    private static let scaleRange: ClosedRange<CGFloat> = 0.1...8
    /// Espaço em volta de cada página, em pontos da página.
    private static let pageMargin: CGFloat = 12

    private(set) weak var view: PDFCanvas.ReaderView?
    private weak var model: ViewerModel?
    private var entry: URL?
    private var needsPassword = false
    private var isCurrent = false
    private var commandID: UUID?
    /// Ajuste em uso: a escala acompanha o tamanho da área visível. `nil` com zoom livre.
    private var fit: PDFFit? = .page
    private var applyingScale = false
    /// Já recebeu a posição inicial, com a área visível definida.
    private var placed = false
    private var observers: [NSObjectProtocol] = []
    private var saveTask: Task<Void, Never>?
    private var details: PDFDetails?
    private var contents: PDFContents?
    private var layout = PDFLayout.continuous
    /// Em duas páginas, a capa sozinha, como num livro.
    private var coverAlone = false
    private var theme = PDFTheme.normal
    /// Giro das páginas na tela.
    private var turns = PDFTurns()
    private var presentation: PDFPresentation?
    /// Rotação que cada página tem no arquivo, guardada antes do primeiro giro na tela. Fica com a página, e não
    /// com o leitor, para um leitor novo sobre o mesmo documento não somar o giro outra vez.
    private static let fileRotations = NSMapTable<PDFPage, NSNumber>.weakToStrongObjects()
    /// Pontos de onde a leitura saltou, para Voltar (⌘[) e Avançar (⌘]).
    private var backStack: [PDFLocation] = []
    private var forwardStack: [PDFLocation] = []
    private static let historyLimit = 50
    /// Editor da nota aberta, se houver.
    private(set) var noteEditor: PDFNoteEditor?

    func attach(_ view: PDFCanvas.ReaderView, document: PDFDocument, model: ViewerModel, entry: URL, needsPassword: Bool) {
        self.view = view
        self.model = model
        self.entry = entry
        self.needsPassword = needsPassword
        commandID = model.camera.id

        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        view.pageBreakMargins = NSEdgeInsets(top: Self.pageMargin, left: Self.pageMargin,
                                             bottom: Self.pageMargin, right: Self.pageMargin)
        view.pageShadowsEnabled = false
        view.backgroundColor = .clear
        view.autoScales = false
        view.minScaleFactor = Self.scaleRange.lowerBound
        view.maxScaleFactor = Self.scaleRange.upperBound
        view.document = document
        details = PDFDetails(document: document, needsPassword: needsPassword)
        contents = PDFContents(document: document, url: entry)
        if let scrollView {
            scrollView.drawsBackground = false
            scrollView.contentView.drawsBackground = false
            scrollView.scrollerStyle = .overlay
            // A janela usa fullSizeContentView; sem isto o documento ganha uma margem da altura da barra de título.
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentInsets = NSEdgeInsets()
            scrollView.contentView.postsBoundsChangedNotifications = true
        }
        view.onResize = { [weak self] in self?.viewResized() }
        view.locate = { [weak self] in self?.location }
        view.onJump = { [weak self] origin in self?.jumped(from: origin) }
        view.onPointerDown = { [weak self] event in self?.pointerDown(event) ?? false }
        view.onPointerUp = { [weak self] in self?.pointerUp() }
        view.contextItems = { [weak self] event in self?.contextItems(for: event) ?? [] }
        trackForms()

        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .PDFViewScaleChanged, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scaleChanged() }
            },
            center.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.publishState() }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated {
                    if let self, window != nil, window === self.view?.window { self.savePosition() }
                }
            },
            center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.savePosition() }
            },
            center.addObserver(forName: PDFEdits.didEditAnnotations, object: nil, queue: .main) { [weak self] note in
                let document = note.object as? PDFDocument
                let pages = note.userInfo?["pages"] as? [PDFPage] ?? []
                MainActor.assumeIsolated {
                    guard let view = self?.view, document != nil, view.document === document else { return }
                    pages.forEach(view.annotationsChanged(on:))
                }
            },
        ]
        // O valor digitado num campo de formulário só vale quando a edição termina.
        for name in [NSText.didEndEditingNotification, NSControl.textDidEndEditingNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let editor = note.object as? NSView
                MainActor.assumeIsolated {
                    guard let self, let view = self.view, let editor, editor.isDescendant(of: view) else { return }
                    self.syncForms()
                }
            })
        }
        if let clip = scrollView?.contentView {
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scrolled() }
            })
        }
    }

    func update(isCurrent: Bool, command: CameraCommand) {
        // Ao trocar de arquivo, o modelo muda antes de a interface entregar o novo `isCurrent`; sem conferir
        // o modelo, o ajuste pedido para o próximo arquivo seria aplicado (e guardado) neste.
        let isCurrent = isCurrent && model?.current?.url == entry
        let becameCurrent = isCurrent && !self.isCurrent
        if self.isCurrent && !isCurrent { resign() }
        self.isCurrent = isCurrent
        if becameCurrent {
            installKeyHandler()
            publishState()
            reportCamera()
            // Antes da posição inicial, a busca começaria da primeira página em vez de onde a leitura parou.
            if placed { model?.pdfSearch.attach(self) }
        }
        if isCurrent, commandID != command.id {
            commandID = command.id
            if !command.opensFile { perform(command.action) }
        }
    }

    /// O arquivo foi recarregado: troca o documento e volta ao mesmo ponto, com o mesmo ajuste ou zoom.
    func replace(_ document: PDFDocument, needsPassword: Bool) {
        guard let view, view.document !== document else { return }
        let previous = location
        let scale = view.scaleFactor
        self.needsPassword = needsPassword
        applyingScale = true
        view.document = document
        applyingScale = false
        let count = document.pageCount
        turns.limit(to: count)
        if !turns.isEmpty { applyTurns(to: document, everyPage: false) }
        details = PDFDetails(document: document, needsPassword: needsPassword)
        if let entry { contents = PDFContents(document: document, url: entry) }
        trackForms()
        backStack.removeAll { $0.page >= count }
        forwardStack.removeAll { $0.page >= count }
        if placed {
            setScale(fit.flatMap { fitScale($0) } ?? scale, keepingCenter: false)
            if let previous { move(to: previous) }
            reportCamera()
        }
        publishState()
        if isCurrent { model?.pdfSearch.refresh(self) }
    }

    func detach() {
        presentation?.end()
        noteEditor?.finish()
        resign()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        view?.onResize = nil
        view?.locate = nil
        view?.onJump = nil
    }

    // MARK: Navegação

    var canGoToPreviousPage: Bool { view?.canGoToPreviousPage ?? false }
    var canGoToNextPage: Bool { view?.canGoToNextPage ?? false }

    func goToPreviousPage() { view?.goToPreviousPage(nil) }
    func goToNextPage() { view?.goToNextPage(nil) }

    /// Vai para a página digitada: o número, de 1 ao total, ou o rótulo impresso nela, como "iv".
    /// Devolve `false` se nenhuma página corresponder.
    func goToPage(_ text: String) -> Bool {
        guard let view, let document = view.document, document.pageCount > 0 else { return false }
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return false }
        var index: Int?
        if let number = Int(query), number >= 1, number <= document.pageCount {
            index = number - 1
        } else {
            index = (0..<document.pageCount).first { position in
                document.page(at: position)?.label?.caseInsensitiveCompare(query) == .orderedSame
            }
        }
        guard let index, let page = document.page(at: index) else { return false }
        view.go(to: page)
        return true
    }

    // MARK: Histórico

    /// Volta ao ponto de onde o último salto partiu.
    func goBack() {
        guard let target = backStack.popLast(), let current = location else { return }
        forwardStack.append(current)
        show(target)
    }

    /// Refaz o salto desfeito por Voltar.
    func goForward() {
        guard let target = forwardStack.popLast(), let current = location else { return }
        backStack.append(current)
        show(target)
    }

    private func show(_ target: PDFLocation) {
        move(to: target)
        publishState()
    }

    /// Leva o ponto ao canto superior esquerdo da área visível, sem entrar no histórico. Pelo próprio PDFView,
    /// que assim atualiza a página atual e funciona também na exibição de uma página por vez.
    private func move(to target: PDFLocation) {
        guard let view, let document = view.document, document.pageCount > 0,
              let page = document.page(at: min(max(target.page, 0), document.pageCount - 1)) else { return }
        view.withoutHistory { view.go(to: PDFDestination(page: page, at: target.point)) }
    }

    /// Lembra o ponto de partida se o documento andou de verdade: o clique que só seleciona texto também
    /// passa por `go(to:)`, sem sair do lugar.
    private func jumped(from origin: PDFLocation) {
        // O PDFView termina o salto antes de devolver; mesmo assim, a leitura do destino fica para depois.
        DispatchQueue.main.async { [weak self] in
            guard let self, let view = self.view, let current = self.location, view.scaleFactor > 0 else { return }
            let visibleHeight = view.bounds.height / view.scaleFactor
            guard current.page != origin.page || abs(current.point.y - origin.point.y) > visibleHeight / 2 else { return }
            if self.backStack.last != origin { self.backStack.append(origin) }
            if self.backStack.count > Self.historyLimit { self.backStack.removeFirst() }
            self.forwardStack.removeAll()
            self.publishState()
        }
    }

    func goToPage(index: Int) {
        guard let view, let page = view.document?.page(at: index) else { return }
        view.go(to: page)
    }

    func go(to destination: PDFDestination) {
        view?.go(to: destination)
    }

    /// Rola até a ocorrência ficar à vista, longe dos controles flutuantes, e a seleciona.
    /// Se ela já estiver bem à vista, o documento não se move.
    func reveal(_ selection: PDFSelection) {
        guard let view, let page = selection.pages.first, let scrollView else { return }
        view.layoutDocumentView()
        let rect = view.convert(selection.bounds(for: page), from: page)
        let comfortable = view.bounds.insetBy(dx: 24, dy: min(110, view.bounds.height / 4))
        if !comfortable.contains(rect) {
            let clip = scrollView.contentView
            let target = clip.convert(CGPoint(x: rect.midX, y: rect.midY), from: view)
            let center = clip.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), from: view)
            var origin = clip.bounds.origin
            origin.y += target.y - center.y
            if rect.minX < comfortable.minX || rect.maxX > comfortable.maxX { origin.x += target.x - center.x }
            clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: origin, size: clip.bounds.size)).origin)
            scrollView.reflectScrolledClipView(clip)
        }
        view.setCurrentSelection(selection, animate: true)
    }

    /// Devolve o teclado ao documento, para as setas e o Espaço rolarem as páginas.
    func focusDocument() {
        guard let view, let window = view.window else { return }
        window.makeFirstResponder(view)
    }

    private func publishState() {
        guard isCurrent, let model, let view, let document = view.document else { return }
        let page = view.currentPage
        let state = PDFNavigation.State(
            page: page.map { document.index(for: $0) + 1 } ?? 1,
            pageCount: document.pageCount,
            canGoBack: view.canGoToPreviousPage,
            canGoForward: view.canGoToNextPage,
            fit: fit,
            pageSize: (page ?? document.page(at: 0)).map(PDFDetails.size(of:)) ?? .zero,
            backPage: backStack.last.map { $0.page + 1 },
            forwardPage: forwardStack.last.map { $0.page + 1 },
            layout: layout,
            coverAlone: coverAlone,
            turns: turns
        )
        let details = details
        let contents = contents
        let navigation = model.pdf
        // Fora do ciclo de atualização do SwiftUI, que não aceita mudanças publicadas durante a renderização.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrent else { return }
            navigation.show(self, state: state, details: details, contents: contents)
        }
    }

    // MARK: Exibição

    /// Troca o modo de exibição e continua no mesmo ponto, com o mesmo ajuste.
    func setLayout(_ layout: PDFLayout, coverAlone: Bool) {
        guard let view, let document = view.document, layout != self.layout || coverAlone != self.coverAlone else { return }
        // Em duas páginas, o canto superior esquerdo fica na página da esquerda; a página atual (a do contador)
        // é que precisa continuar à vista. O ponto exato só vale quando o canto está nela.
        let here = location
        let current = view.currentPage.map { document.index(for: $0) }.flatMap { $0 == NSNotFound ? nil : $0 }
        applyLayout(layout, coverAlone: coverAlone)
        if placed {
            if let fit, let scale = fitScale(fit) { setScale(scale, keepingCenter: false) }
            if let here, here.page == current || current == nil {
                move(to: here)
            } else if let current, let page = document.page(at: current) {
                view.withoutHistory { view.go(to: page) }
            }
            reportCamera()
        }
        publishState()
        scrolled()
        view.window?.makeFirstResponder(view)
    }

    private func applyLayout(_ layout: PDFLayout, coverAlone: Bool) {
        guard let view else { return }
        self.layout = layout
        self.coverAlone = coverAlone
        switch layout {
        case .continuous: view.displayMode = .singlePageContinuous
        case .single: view.displayMode = .singlePage
        case .twoUp: view.displayMode = .twoUpContinuous
        }
        view.displaysAsBook = layout == .twoUp && coverAlone
        view.layoutDocumentView()
    }

    // MARK: Apresentação

    /// Abre a apresentação na tela da janela, a partir da página atual.
    func present() {
        guard presentation == nil, let view, let document = view.document, document.pageCount > 0,
              let screen = view.window?.screen ?? NSScreen.main else { return }
        let start = view.currentPage.map { document.index(for: $0) }.flatMap { $0 == NSNotFound ? nil : $0 } ?? 0
        let presentation = PDFPresentation(document: document, page: start, screen: screen)
        presentation.onEnd = { [weak self] index in self?.presentationEnded(at: index) }
        self.presentation = presentation
        model?.pdf.setPresenting(true)
        presentation.start()
    }

    func endPresentation() {
        presentation?.end()
    }

    /// De volta à leitura, na página em que a apresentação parou; Voltar (⌘[) leva aonde a leitura estava.
    private func presentationEnded(at index: Int) {
        presentation = nil
        model?.pdf.setPresenting(false)
        guard let view, let document = view.document else { return }
        let current = view.currentPage.map { document.index(for: $0) }
        if index != current { goToPage(index: index) }
        view.window?.makeKeyAndOrderFront(nil)
        focusDocument()
    }

    // MARK: Giro

    /// Gira a página atual, ou todas, em quartos de volta (positivo no sentido horário), só na tela.
    func rotate(by delta: Int, allPages: Bool) {
        guard let view, let document = view.document, let page = view.currentPage else { return }
        let index = document.index(for: page)
        guard index != NSNotFound else { return }
        if allPages {
            turns.rotateAll(by: delta)
            applyTurns(to: document, everyPage: true)
        } else {
            turns.rotate(page: index, by: delta)
            applyTurn(to: page, at: index)
        }
        turnsChanged(showing: page)
    }

    /// Devolve todas as páginas à orientação do arquivo.
    func resetRotation() {
        guard let view, let document = view.document, !turns.isEmpty else { return }
        let page = view.currentPage
        let touched = turns.document == 0 ? Array(turns.pages.keys) : Array(0..<document.pageCount)
        turns = PDFTurns()
        for index in touched {
            if let page = document.page(at: index) { applyTurn(to: page, at: index) }
        }
        turnsChanged(showing: page)
    }

    /// Refaz o layout com as páginas giradas e mostra a página desde o topo, com o mesmo ajuste.
    private func turnsChanged(showing page: PDFPage?) {
        guard let view else { return }
        view.layoutDocumentView()
        if placed {
            if let fit, let scale = fitScale(fit) { setScale(scale, keepingCenter: false) }
            if let page { view.withoutHistory { view.go(to: page) } }
            reportCamera()
        }
        publishState()
        scrolled()
    }

    /// Aplica o giro guardado às páginas: a todas, ou só às giradas sozinhas quando o documento todo não gira.
    private func applyTurns(to document: PDFDocument, everyPage: Bool) {
        let indices = everyPage || turns.document != 0 ? Array(0..<document.pageCount) : Array(turns.pages.keys)
        for index in indices where index < document.pageCount {
            if let page = document.page(at: index) { applyTurn(to: page, at: index) }
        }
    }

    private func applyTurn(to page: PDFPage, at index: Int) {
        let original: Int
        if let stored = Self.fileRotations.object(forKey: page) {
            original = stored.intValue
        } else {
            original = page.rotation
            Self.fileRotations.setObject(NSNumber(value: original), forKey: page)
        }
        let rotation = (original + turns.turns(of: index) * 90) % 360
        if page.rotation != rotation { page.rotation = rotation }
    }

    /// Aplica o tema de leitura por filtros do Core Image sobre o que o PDFView desenha.
    func apply(_ theme: PDFTheme) {
        guard let view, theme != self.theme || view.contentFilters.isEmpty != (theme == .normal) else { return }
        self.theme = theme
        view.wantsLayer = true
        view.layerUsesCoreImageFilters = true
        view.contentFilters = theme.makeFilters()
    }

    // MARK: Anotações

    private var editContext: PDFEditContext? {
        guard let document = view?.document, let entry else { return nil }
        return PDFEditContext(document: document, url: entry, needsPassword: needsPassword)
    }

    /// Desfazer e Refazer do documento.
    var undoManager: UndoManager? { view?.document.map(PDFEdits.undoManager(for:)) }

    /// O PDF aceita marcações e notas; alguns protegidos não aceitam.
    var canAnnotate: Bool { view?.document?.allowsCommenting == true }

    var hasTextSelection: Bool {
        !(view?.currentSelection?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Destaca, sublinha ou risca o texto selecionado, na cor escolhida.
    func markSelection(_ kind: PDFMarkupKind, color: PDFMarkupColor = .current) {
        guard canAnnotate, let view, let selection = view.currentSelection, let context = editContext else {
            NSSound.beep()
            return
        }
        let made = kind.annotations(for: selection, color: color)
        guard !made.isEmpty else {
            NSSound.beep()
            return
        }
        PDFEdits.perform(kind.noun, in: context, pages: made.map(\.page)) {
            for (page, annotation) in made { page.addAnnotation(annotation) }
        } undo: {
            for (page, annotation) in made { page.removeAnnotation(annotation) }
        }
        view.clearSelection()
    }

    func remove(_ annotation: PDFAnnotation, on page: PDFPage) {
        guard let context = editContext else { return }
        let name = PDFNote.isNote(annotation) ? "remoção da nota"
            : "remoção do \(PDFMarkupKind(annotation: annotation)?.noun ?? "destaque")"
        PDFEdits.perform(name, in: context, pages: [page]) {
            page.removeAnnotation(annotation)
        } undo: {
            page.addAnnotation(annotation)
        }
    }

    func recolor(_ annotation: PDFAnnotation, on page: PDFPage, to color: PDFMarkupColor) {
        guard let context = editContext else { return }
        let old = annotation.color
        let new = PDFMarkupKind(annotation: annotation)?.paint(color) ?? color.color
        PDFEdits.perform("mudança de cor", in: context, pages: [page]) {
            annotation.color = new
        } undo: {
            annotation.color = old
        }
    }

    /// Cria uma nota e abre o editor. Sem um ponto, a nota vai ao lado da seleção, ou ao canto da parte visível
    /// da página atual.
    func addNote(at point: CGPoint? = nil) {
        guard canAnnotate, let view else {
            NSSound.beep()
            return
        }
        let page: PDFPage
        let spot: CGPoint
        if let point, let target = view.page(for: point, nearest: true) {
            page = target
            spot = view.convert(point, to: target)
        } else if let selection = view.currentSelection, let target = selection.pages.first, hasTextSelection {
            let bounds = selection.bounds(for: target)
            page = target
            spot = CGPoint(x: bounds.maxX + 4, y: bounds.maxY)
        } else if let target = view.currentPage {
            let box = target.bounds(for: view.displayBox)
            let visible = view.convert(view.bounds, to: target).intersection(box)
            let area = visible.isEmpty ? box : visible
            page = target
            spot = CGPoint(x: area.minX + 24, y: area.maxY - 24)
        } else {
            return
        }
        let note = PDFNote.make(at: spot, on: page, color: .current)
        // Fica fora do Desfazer até ganhar texto; vazia, some ao fechar o editor.
        page.addAnnotation(note)
        view.annotationsChanged(on: page)
        editNote(note, on: page, isNew: true)
    }

    func editNote(_ note: PDFAnnotation, on page: PDFPage, isNew: Bool = false) {
        guard let view else { return }
        noteEditor?.finish()
        let editor = PDFNoteEditor(text: note.contents ?? "") { [weak self] text in
            self?.noteClosed(note, on: page, isNew: isNew, text: text)
        }
        noteEditor = editor
        editor.show(relativeTo: view.convert(note.bounds, from: page), of: view)
    }

    private func noteClosed(_ note: PDFAnnotation, on page: PDFPage, isNew: Bool, text: String) {
        noteEditor = nil
        let old = note.contents ?? ""
        if isNew {
            page.removeAnnotation(note)
            view?.annotationsChanged(on: page)
            if !text.isEmpty, let context = editContext {
                note.contents = text
                PDFEdits.perform("nota", in: context, pages: [page]) {
                    page.addAnnotation(note)
                } undo: {
                    page.removeAnnotation(note)
                }
            }
        } else if text != old, let context = editContext {
            PDFEdits.perform("texto da nota", in: context, pages: [page]) {
                note.contents = text
            } undo: {
                note.contents = old
            }
        }
        if isCurrent { focusDocument() }
    }

    /// Nota ou marcação sob o ponto, nas coordenadas do `PDFView`.
    private func annotation(at point: CGPoint) -> (page: PDFPage, annotation: PDFAnnotation)? {
        guard let view, let page = view.page(for: point, nearest: false) else { return nil }
        let spot = view.convert(point, to: page)
        for annotation in page.annotations.reversed() {
            if PDFNote.isNote(annotation) {
                if annotation.bounds.insetBy(dx: -3, dy: -3).contains(spot) { return (page, annotation) }
            } else if PDFMarkupKind(annotation: annotation) != nil,
                      PDFMarkupKind.lines(of: annotation).contains(where: { $0.insetBy(dx: -1, dy: -2).contains(spot) }) {
                return (page, annotation)
            }
        }
        return nil
    }

    private func pointerDown(_ event: NSEvent) -> Bool {
        guard canAnnotate, event.clickCount == 1, let view,
              let (page, annotation) = annotation(at: view.convert(event.locationInWindow, from: nil)),
              PDFNote.isNote(annotation) else { return false }
        editNote(annotation, on: page)
        return true
    }

    private func pointerUp() {
        syncForms()
        if model?.pdf.isMarking == true, hasTextSelection { markSelection(.current) }
    }

    private func contextItems(for event: NSEvent) -> [NSMenuItem] {
        guard let view, canAnnotate else { return [] }
        let point = view.convert(event.locationInWindow, from: nil)
        if let (page, annotation) = annotation(at: point) {
            var items: [NSMenuItem] = []
            if PDFNote.isNote(annotation) {
                items.append(PDFMenuAction("Editar nota") { [weak self] in self?.editNote(annotation, on: page) })
                items.append(PDFMenuAction("Apagar nota") { [weak self] in self?.remove(annotation, on: page) })
            } else if let kind = PDFMarkupKind(annotation: annotation) {
                items.append(PDFMenuAction("Apagar \(kind.noun)") { [weak self] in self?.remove(annotation, on: page) })
            }
            let colors = NSMenu(title: "Cor")
            for color in PDFMarkupColor.allCases {
                colors.addItem(PDFMenuAction(color.title) { [weak self] in self?.recolor(annotation, on: page, to: color) })
            }
            let colorItem = NSMenuItem(title: "Cor", action: nil, keyEquivalent: "")
            colorItem.submenu = colors
            items.append(colorItem)
            return items
        }
        var items: [NSMenuItem] = []
        if hasTextSelection {
            for kind in PDFMarkupKind.allCases {
                items.append(PDFMenuAction(kind.command, key: kind.key, modifiers: [.control, .command]) { [weak self] in
                    self?.markSelection(kind)
                })
            }
        }
        if view.page(for: point, nearest: false) != nil {
            items.append(PDFMenuAction("Adicionar nota aqui") { [weak self] in self?.addNote(at: point) })
        }
        return items
    }

    // MARK: Formulários

    private func trackForms() {
        if let context = editContext { PDFEdits.trackForms(in: context) }
    }

    func syncForms() {
        if let document = view?.document { PDFEdits.syncForms(of: document) }
    }

    /// Confirma o valor do campo de formulário que está sendo digitado.
    func endFormEditing() {
        guard let view, let window = view.window,
              let responder = window.firstResponder as? NSView, responder !== view, responder.isDescendant(of: view) else { return }
        window.makeFirstResponder(view)
    }

    // MARK: Cópia

    /// Grava o documento, com as anotações e os campos, sem o giro da tela, e guarda a posição de leitura para a cópia.
    func writeCopy(to destination: URL) throws {
        guard let view, let document = view.document else { throw CocoaError(.fileWriteUnknown) }
        noteEditor?.finish()
        endFormEditing()
        syncForms()
        var rotations: [Int: Int] = [:]
        if !turns.isEmpty {
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index), let original = Self.fileRotations.object(forKey: page)?.intValue,
                      original != page.rotation else { continue }
                rotations[index] = original
            }
        }
        let password = needsPassword ? entry.flatMap(PDFPasswords.password(for:)) : nil
        try PDFEdits.writeCopy(of: document, password: password, fileRotations: rotations, to: destination)
        savePosition()
        if let entry, destination.standardizedFileURL != entry.standardizedFileURL {
            PDFReadingMemory.save(PDFReadingMemory.position(for: entry), for: destination)
            if let password { PDFPasswords.remember(password, for: destination) }
        }
    }

    // MARK: Impressão

    var canPrint: Bool { view?.document?.allowsPrinting == true && view?.window != nil }

    /// Abre o painel de impressão do macOS em uma folha da janela, com a página reduzida ao papel se preciso.
    func printDocument() {
        guard let view, let window = view.window, window.attachedSheet == nil else { return }
        guard let document = view.document, document.allowsPrinting,
              let info = NSPrintInfo.shared.copy() as? NSPrintInfo,
              let operation = document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true) else {
            NSSound.beep()
            return
        }
        if let entry { operation.jobTitle = entry.deletingPathExtension().lastPathComponent }
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.printPanel.options.formUnion([.showsCopies, .showsPageRange, .showsPaperSize,
                                                .showsOrientation, .showsScaling, .showsPreview])
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    // MARK: Câmera

    private var scrollView: NSScrollView? {
        view?.subviews.lazy.compactMap { $0 as? NSScrollView }.first
    }

    private func perform(_ action: CameraAction) {
        guard let view else { return }
        switch action {
        case .fit:
            setFit(.page)
        case .actual:
            zoom(to: 1)
        case .closer:
            zoom(to: view.scaleFactor * Self.zoomStep)
        case .farther:
            zoom(to: view.scaleFactor / Self.zoomStep)
        }
    }

    /// Passa a ajustar a página à janela ou à largura, e mantém o ajuste ao redimensionar.
    func setFit(_ fit: PDFFit) {
        self.fit = fit
        if placed { applyFit() }
        publishState()
        scrolled()
    }

    /// Escala em que a página atual cabe inteira (ou só na largura) na área visível, com a margem entre páginas.
    private func fitScale(_ fit: PDFFit) -> CGFloat? {
        guard let view, let page = view.currentPage ?? view.document?.page(at: 0),
              view.bounds.width > 0, view.bounds.height > 0 else { return nil }
        // A linha da página, com as margens e, em duas páginas, a vizinha; o PDFView a mede na escala atual.
        let row = view.rowSize(for: page)
        guard view.scaleFactor > 0, row.width > 0, row.height > 0 else { return nil }
        let width = row.width / view.scaleFactor
        let height = row.height / view.scaleFactor
        let byWidth = view.bounds.width / width
        let scale = fit == .width ? byWidth : min(byWidth, view.bounds.height / height)
        return Self.clamp(scale)
    }

    private static func clamp(_ scale: CGFloat) -> CGFloat {
        min(max(scale, scaleRange.lowerBound), scaleRange.upperBound)
    }

    private func applyFit() {
        guard let fit, let scale = fitScale(fit) else { return }
        setScale(scale, keepingCenter: true)
        reportCamera()
    }

    /// Primeira exibição: volta ao ponto onde a leitura parou ou começa no topo, com a página inteira à vista.
    private func place() {
        guard let view, let document = view.document, view.bounds.width > 0, view.bounds.height > 0 else { return }
        if let entry, let saved = PDFReadingMemory.position(for: entry), saved.page >= 0, saved.page < document.pageCount {
            turns = saved.rotation
            turns.limit(to: document.pageCount)
            if !turns.isEmpty { applyTurns(to: document, everyPage: false) }
            applyLayout(saved.layout ?? .continuous, coverAlone: saved.cover ?? false)
            fit = saved.fit
            setScale(saved.fit.flatMap { fitScale($0) } ?? Self.clamp(saved.scale), keepingCenter: false)
            move(to: PDFLocation(page: saved.page, point: CGPoint(x: saved.x, y: saved.y)))
        } else {
            fit = .page
            guard let scale = fitScale(.page) else { return }
            setScale(scale, keepingCenter: false)
            scrollToTop()
        }
        placed = true
        reportCamera()
        publishState()
        if isCurrent { model?.pdfSearch.attach(self) }
    }

    private func scrollToTop() {
        guard let view, let scrollView, let document = scrollView.documentView else { return }
        view.layoutDocumentView()
        let clip = scrollView.contentView
        let top = document.isFlipped ? document.bounds.minY : document.bounds.maxY - clip.bounds.height
        let target = CGRect(origin: CGPoint(x: clip.bounds.minX, y: top), size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(target).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    /// Ponto de leitura atual: a página no canto superior esquerdo da área visível e o ponto dela ali.
    private var location: PDFLocation? {
        guard let view, let document = view.document, let corner = visibleCorner,
              let page = view.page(for: corner, nearest: true) else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound else { return nil }
        return PDFLocation(page: index, point: view.convert(corner, to: page))
    }

    /// Canto superior esquerdo da área visível, nas coordenadas do `PDFView`.
    private var visibleCorner: CGPoint? {
        guard let view else { return nil }
        return CGPoint(x: view.bounds.minX, y: view.isFlipped ? view.bounds.minY : view.bounds.maxY)
    }

    private func zoom(to value: CGFloat) {
        fit = nil
        setScale(Self.clamp(value), keepingCenter: true)
        reportCamera()
        publishState()
    }

    /// Muda a escala sem tirar o modo de ajuste; `keepingCenter` mantém o centro da área visível no mesmo
    /// ponto do documento.
    private func setScale(_ scale: CGFloat, keepingCenter: Bool) {
        guard let view else { return }
        let clip = scrollView?.contentView
        let center = clip.map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) }
        applyingScale = true
        view.autoScales = false
        view.scaleFactor = scale
        applyingScale = false
        guard keepingCenter, let clip, let center else { return }
        view.layoutDocumentView()
        let origin = CGPoint(x: center.x - clip.bounds.width / 2, y: center.y - clip.bounds.height / 2)
        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: origin, size: clip.bounds.size)).origin)
        scrollView?.reflectScrolledClipView(clip)
    }

    private func viewResized() {
        if !placed {
            place()
        } else if fit != nil {
            applyFit()
        } else {
            reportCamera()
        }
    }

    /// Zoom pela pinça, pelo menu de contexto do PDFView ou por nós mesmos.
    private func scaleChanged() {
        if !applyingScale { fit = nil }
        reportCamera()
        publishState()
    }

    private func reportCamera() {
        guard isCurrent, let view, let model, model.current?.url == entry else { return }
        let zoom = view.scaleFactor
        let fits = fit != nil || view.autoScales
        DispatchQueue.main.async { [weak self, weak model] in
            guard let self, self.isCurrent, model?.current?.url == self.entry else { return }
            model?.cameraReading.update(zoom: zoom, fits: fits)
        }
    }

    // MARK: Posição de leitura

    /// Guarda a posição pouco depois de a rolagem ou o zoom pararem.
    private func scrolled() {
        guard placed else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.savePosition()
        }
    }

    private func savePosition() {
        saveTask?.cancel()
        saveTask = nil
        guard placed, let entry, let view, let location else { return }
        // O começo do documento com a página inteira à vista é como todo PDF abre; não precisa ser lembrado.
        let opensAsDefault = location.page == 0 && fit == .page && layout == .continuous && !coverAlone && turns.isEmpty
        var position = PDFReadingMemory.Position(page: location.page, x: location.point.x, y: location.point.y, fit: fit,
                                                 scale: view.scaleFactor, date: Date(),
                                                 layout: layout == .continuous ? nil : layout, cover: coverAlone ? true : nil)
        position.setRotation(turns)
        PDFReadingMemory.save(opensAsDefault ? nil : position, for: entry)
    }

    // MARK: Teclado

    /// ↑ ↓ Page Up/Down, Home, End e Espaço rolam o documento mesmo antes do primeiro clique.
    /// ← e → sem modificadores continuam trocando de arquivo.
    private func installKeyHandler() {
        guard let model else { return }
        model.mediaKeyHandler = { [weak self] event in self?.handleKey(event) ?? false }
        model.pdf.keyOwner = ObjectIdentifier(self)
    }

    private func resign() {
        savePosition()
        endFormEditing()
        syncForms()
        guard let model else { return }
        model.pdfSearch.detach(self)
        // Só limpa o tratador se ainda for o deste leitor e nenhum vídeo tiver assumido as teclas.
        if model.pdf.keyOwner == ObjectIdentifier(self) {
            model.pdf.keyOwner = nil
            if model.current?.kind != .video { model.mediaKeyHandler = nil }
        }
        let navigation = model.pdf
        DispatchQueue.main.async { [weak self] in
            guard let self else { navigation.clear(nil); return }
            navigation.clear(self)
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard isCurrent, let view, let window = view.window, event.window === window else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let scrolls: Set<UInt16> = [126, 125, 116, 121, 115, 119] // ↑ ↓ Page Up, Page Down, Home, End
        let handles = (scrolls.contains(event.keyCode) && !modifiers.contains(.control))
            || (event.keyCode == 49 && modifiers.isSubset(of: .shift)) // Espaço e ⇧Espaço
        guard handles else { return false }
        if let responder = window.firstResponder as? NSView, responder === view || responder.isDescendant(of: view) {
            return false // O PDFView já recebe a tecla.
        }
        window.makeFirstResponder(view)
        view.keyDown(with: event)
        return true
    }
}
