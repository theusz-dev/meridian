import AppKit
import PDFKit
import SwiftUI

/// `PDFView` com rolagem contínua, integrado à câmera, ao leitor de zoom e às teclas do Meridian.
struct PDFCanvas: NSViewRepresentable {
    @ObservedObject var model: ViewerModel
    let entry: MediaEntry
    let document: PDFDocument
    let isCurrent: Bool

    func makeCoordinator() -> PDFReader { PDFReader() }

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        context.coordinator.attach(view, document: document, model: model, entry: entry.url)
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        context.coordinator.update(isCurrent: isCurrent, command: model.camera)
    }

    static func dismantleNSView(_ view: ReaderView, coordinator: PDFReader) {
        coordinator.detach()
    }

    /// Avisa quando o tamanho muda, para o ajuste à janela acompanhar o redimensionamento.
    final class ReaderView: PDFView {
        var onResize: (() -> Void)?

        override func setFrameSize(_ newSize: NSSize) {
            let changed = newSize != frame.size
            super.setFrameSize(newSize)
            if changed { onResize?() }
        }
    }
}

/// Liga um `PDFView` ao `ViewerModel`: câmera, leitura do zoom, navegação por páginas e teclado.
@MainActor
final class PDFReader: NSObject {
    private static let zoomStep: CGFloat = 1.3
    private static let scaleRange: ClosedRange<CGFloat> = 0.1...8
    /// Espaço em volta de cada página, em pontos da página.
    private static let pageMargin: CGFloat = 12

    private(set) weak var view: PDFCanvas.ReaderView?
    private weak var model: ViewerModel?
    private var entry: URL?
    private var isCurrent = false
    private var commandID: UUID?
    /// Ajustado à janela: a escala acompanha o tamanho da área visível.
    private var fitting = true
    private var applyingScale = false
    /// Já recebeu o primeiro ajuste com a área visível definida.
    private var placed = false
    private var observers: [NSObjectProtocol] = []

    func attach(_ view: PDFCanvas.ReaderView, document: PDFDocument, model: ViewerModel, entry: URL) {
        self.view = view
        self.model = model
        self.entry = entry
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
        if let scrollView {
            scrollView.drawsBackground = false
            scrollView.contentView.drawsBackground = false
            scrollView.scrollerStyle = .overlay
            // A janela usa fullSizeContentView; sem isto o documento ganha uma margem da altura da barra de título.
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentInsets = NSEdgeInsets()
        }
        view.onResize = { [weak self] in self?.viewResized() }

        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .PDFViewScaleChanged, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scaleChanged() }
            },
            center.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.publishPage() }
            },
        ]
    }

    func update(isCurrent: Bool, command: CameraCommand) {
        let becameCurrent = isCurrent && !self.isCurrent
        if self.isCurrent && !isCurrent { resign() }
        self.isCurrent = isCurrent
        if becameCurrent {
            installKeyHandler()
            publishPage()
            reportCamera()
        }
        if isCurrent, commandID != command.id {
            commandID = command.id
            perform(command.action)
        }
    }

    func detach() {
        resign()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        view?.onResize = nil
    }

    // MARK: Navegação

    var canGoToPreviousPage: Bool { view?.canGoToPreviousPage ?? false }
    var canGoToNextPage: Bool { view?.canGoToNextPage ?? false }

    func goToPreviousPage() { view?.goToPreviousPage(nil) }
    func goToNextPage() { view?.goToNextPage(nil) }

    private func publishPage() {
        guard isCurrent, let model, let view, let document = view.document else { return }
        let page = view.currentPage.map { document.index(for: $0) + 1 } ?? 1
        let navigation = model.pdf
        // Fora do ciclo de atualização do SwiftUI, que não aceita mudanças publicadas durante a renderização.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrent else { return }
            navigation.show(self, page: page, count: document.pageCount)
        }
    }

    // MARK: Câmera

    private var scrollView: NSScrollView? {
        view?.subviews.lazy.compactMap { $0 as? NSScrollView }.first
    }

    private func perform(_ action: CameraAction) {
        guard let view else { return }
        switch action {
        case .fit:
            fitting = true
            applyFit()
        case .actual:
            zoom(to: 1)
        case .closer:
            zoom(to: view.scaleFactor * Self.zoomStep)
        case .farther:
            zoom(to: view.scaleFactor / Self.zoomStep)
        }
    }

    /// Escala em que a página atual cabe inteira na área visível, com a margem entre páginas.
    private var fitScale: CGFloat? {
        guard let view, let page = view.currentPage ?? view.document?.page(at: 0),
              view.bounds.width > 0, view.bounds.height > 0 else { return nil }
        let box = page.bounds(for: view.displayBox).size
        let sideways = !(page.rotation / 90).isMultiple(of: 2)
        let size = sideways ? CGSize(width: box.height, height: box.width) : box
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(view.bounds.width / (size.width + 2 * Self.pageMargin),
                        view.bounds.height / (size.height + 2 * Self.pageMargin))
        return min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
    }

    private func applyFit() {
        guard let view, let scale = fitScale else { return }
        if placed {
            setScale(scale, keepingCenter: true)
        } else {
            // Primeira exibição: começa no topo do documento, com a margem acima da primeira página.
            setScale(scale, keepingCenter: false)
            view.layoutDocumentView()
            if let scrollView, let document = scrollView.documentView {
                let clip = scrollView.contentView
                let top = document.isFlipped ? document.bounds.minY : document.bounds.maxY - clip.bounds.height
                let target = CGRect(origin: CGPoint(x: clip.bounds.minX, y: top), size: clip.bounds.size)
                clip.scroll(to: clip.constrainBoundsRect(target).origin)
                scrollView.reflectScrolledClipView(clip)
            }
            placed = true
        }
        reportCamera()
    }

    private func zoom(to value: CGFloat) {
        fitting = false
        setScale(min(max(value, Self.scaleRange.lowerBound), Self.scaleRange.upperBound), keepingCenter: true)
        reportCamera()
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
        if fitting { applyFit() } else { reportCamera() }
    }

    /// Zoom pela pinça, pelo menu de contexto do PDFView ou por nós mesmos.
    private func scaleChanged() {
        if !applyingScale { fitting = false }
        reportCamera()
    }

    private func reportCamera() {
        guard isCurrent, let view, let model, model.current?.url == entry else { return }
        let zoom = view.scaleFactor
        let fits = fitting || view.autoScales
        DispatchQueue.main.async { [weak self, weak model] in
            guard let self, self.isCurrent, model?.current?.url == self.entry else { return }
            model?.cameraReading.update(zoom: zoom, fits: fits)
        }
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
        guard let model else { return }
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
