import AppKit
import Combine
import SwiftUI

@MainActor
final class ViewerWindowController: NSWindowController, NSWindowDelegate {
    let model = ViewerModel()
    var onClose: ((NSWindow) -> Void)?
    private var titleSubscription: AnyCancellable?
    private var layoutObservation: NSKeyValueObservation?
    private var editedSubscription: AnyCancellable?
    /// Desfazer da janela quando o arquivo atual não é um PDF.
    private let fallbackUndo = UndoManager()
    /// Todas as janelas do Meridian podem virar abas umas das outras.
    static let tabbingIdentifier = "Meridian.viewer"

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1136, height: 733),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Meridian"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = MeridianTheme.backdropColor
        window.appearance = NSAppearance(named: .darkAqua)
        window.tabbingIdentifier = Self.tabbingIdentifier
        let content = NSHostingView(rootView: ViewerView(model: model).frame(minWidth: 360, minHeight: 280))
        content.safeAreaRegions = []
        content.sizingOptions = [.minSize]
        window.contentView = content

        super.init(window: window)
        window.delegate = self
        model.hostWindow = window
        titleSubscription = model.$current.combineLatest(model.$folder).sink { [weak window] entry, folder in
            if let entry {
                window?.title = entry.name
            } else if let folder {
                window?.title = folder.lastPathComponent.isEmpty ? "/" : folder.lastPathComponent
            } else {
                window?.title = "Meridian"
            }
        }
        // O ponto no botão de fechar mostra que o PDF tem alterações ainda não salvas numa cópia.
        editedSubscription = model.$isCurrentPDFEdited.sink { [weak window] in window?.isDocumentEdited = $0 }
        // A barra de abas aparece sob a barra de título transparente e cobriria o topo do arquivo e os controles.
        layoutObservation = window.observe(\.contentLayoutRect, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateTopInset() }
        }
    }

    func updateTopInset() {
        guard let window, let content = window.contentView else { return }
        let showsTabs = window.tabGroup?.isTabBarVisible == true
        model.setWindowTopInset(showsTabs ? max(0, content.bounds.height - window.contentLayoutRect.maxY) : 0)
    }

    required init?(coder: NSCoder) {
        fatalError("O Meridian cria suas janelas por código.")
    }

    func place(relativeTo source: NSWindow?) {
        guard let window else { return }
        window.center()
        guard let source, let screen = source.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let margin: CGFloat = 26
        let width = min(source.frame.width, max(window.minSize.width, visible.width - 2 * margin))
        let height = min(source.frame.height, max(window.minSize.height, visible.height - 2 * margin))
        let x = source.frame.minX + margin
        let y = source.frame.maxY - height - margin
        let origin = CGPoint(x: x >= visible.minX && x + width <= visible.maxX ? x : visible.minX + margin,
                             y: y >= visible.minY && y + height <= visible.maxY ? y : visible.maxY - height - margin)
        window.setFrame(CGRect(origin: origin, size: CGSize(width: width, height: height)), display: false)
    }

    /// Cada PDF tem o próprio Desfazer, que continua valendo ao voltar a ele.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        (model.current?.kind == .pdf ? model.pdf.undoManager : nil) ?? fallbackUndo
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        model.detachWindow()
        onClose?(window)
    }
}
