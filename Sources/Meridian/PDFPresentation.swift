import AppKit
import PDFKit
import SwiftUI

/// Apresentação do PDF: a tela inteira, uma página por vez sobre fundo preto, sem a barra de menus e o Dock.
/// Usa o mesmo documento do leitor, então as páginas aparecem giradas como na tela; o tema de leitura não vale aqui.
@MainActor
final class PDFPresentation: NSObject {
    let window: NSWindow
    let view: PresentationView
    let hud: PresentationHUD
    /// Recebe a página, a partir de 0, em que a apresentação terminou.
    var onEnd: ((Int) -> Void)?

    private let blankView = NSView()
    private let hudHost: NSHostingView<PresentationOverlay>
    private var hudTimer: Task<Void, Never>?
    private var hoveringHUD = false
    private var previousOptions: NSApplication.PresentationOptions = []
    private var activity: NSObjectProtocol?
    private var observer: NSObjectProtocol?
    private(set) var isRunning = false
    private var ended = false

    private static let digitLimit = 6

    init(document: PDFDocument, page index: Int, screen: NSScreen) {
        window = PresentationWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        view = PresentationView()
        let hud = PresentationHUD()
        self.hud = hud
        hudHost = NSHostingView(rootView: PresentationOverlay(hud: hud, actions: .init()))
        super.init()

        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.setFrame(screen.frame, display: false)
        (window as? PresentationWindow)?.onClose = { [weak self] in self?.end() }

        view.displayMode = .singlePage
        view.displaysPageBreaks = false
        view.pageShadowsEnabled = false
        view.backgroundColor = .black
        view.document = document
        view.autoScales = true
        if let scroll = view.subviews.lazy.compactMap({ $0 as? NSScrollView }).first {
            scroll.hasVerticalScroller = false
            scroll.hasHorizontalScroller = false
        }
        view.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        view.onAdvance = { [weak self] delta in self?.advance(delta) }
        view.onMouseMove = { [weak self] in self?.showHUD() }
        view.isBlank = { [weak self] in self?.hud.blank != nil }
        view.onUnblank = { [weak self] in self?.setBlank(nil) }

        blankView.wantsLayer = true
        blankView.isHidden = true

        hudHost.rootView = PresentationOverlay(hud: hud, actions: .init(
            previous: { [weak self] in self?.advance(-1) },
            next: { [weak self] in self?.advance(1) },
            exit: { [weak self] in self?.end() },
            hover: { [weak self] hovering in self?.hoverHUD(hovering) }
        ))

        let content = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        for subview in [view, blankView, hudHost] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            view.topAnchor.constraint(equalTo: content.topAnchor),
            view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            blankView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            blankView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            blankView.topAnchor.constraint(equalTo: content.topAnchor),
            blankView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            hudHost.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            hudHost.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -28),
        ])
        window.contentView = content

        hud.count = document.pageCount
        go(to: index)
        observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pageChanged() }
        }
        pageChanged()
    }

    /// Página atual, a partir de 0.
    var page: Int {
        guard let document = view.document, let current = view.currentPage else { return 0 }
        let index = document.index(for: current)
        return index == NSNotFound ? 0 : index
    }

    func start() {
        guard !isRunning, !ended else { return }
        isRunning = true
        previousOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        // A tela não apaga nem escurece enquanto a apresentação estiver aberta.
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated],
                                                         reason: "Apresentação de PDF")
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        NSApp.activate()
        hud.hint = true
        showHUD(for: 3)
    }

    func end() {
        guard !ended else { return }
        ended = true
        hudTimer?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if isRunning {
            NSApp.presentationOptions = previousOptions
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            window.orderOut(nil)
        }
        isRunning = false
        onEnd?(page)
    }

    // MARK: Páginas

    func advance(_ delta: Int) {
        if hud.blank != nil {
            setBlank(nil)
            return
        }
        let target = page + delta
        guard let count = view.document?.pageCount, target >= 0, target < count else {
            // Na primeira ou na última página: a barra aparece para quem apresenta ver onde está.
            showHUD(for: 1.5)
            return
        }
        go(to: target)
    }

    func go(to index: Int) {
        guard let document = view.document, document.pageCount > 0,
              let page = document.page(at: min(max(index, 0), document.pageCount - 1)) else { return }
        view.go(to: page)
    }

    private func pageChanged() {
        hud.page = page + 1
    }

    /// Tela preta (B) ou branca (W), para tirar a atenção do slide. Qualquer tecla ou clique volta.
    func setBlank(_ blank: PresentationHUD.Blank?) {
        hud.blank = blank
        blankView.layer?.backgroundColor = blank == .white ? NSColor.white.cgColor : NSColor.black.cgColor
        blankView.isHidden = blank == nil
        if blank != nil { hideHUD() }
    }

    // MARK: Teclado

    /// → ↓ Espaço Page Down Return avançam; ← ↑ ⇧Espaço Page Up voltam; Home e End vão às pontas.
    /// Números seguidos de Return vão até a página; Esc sai.
    func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == [.command, .option] && characters == "p" || modifiers == .command && characters == "." {
            end()
            return true
        }
        guard modifiers.isSubset(of: .shift) else { return false }
        if hud.blank != nil, event.keyCode != 53 {
            // B e W também desfazem a própria tela; qualquer outra tecla só volta ao slide.
            setBlank(nil)
            return true
        }
        if let digit = characters.first, digit.isNumber, digit.isASCII, modifiers.isEmpty {
            if hud.typed.count < Self.digitLimit { hud.typed.append(digit) }
            showHUD()
            return true
        }
        switch event.keyCode {
        case 53: // Esc
            if hud.blank != nil {
                setBlank(nil)
            } else if !hud.typed.isEmpty {
                hud.typed = ""
            } else {
                end()
            }
        case 36, 76: // Return e Enter
            if hud.typed.isEmpty {
                advance(1)
            } else {
                submitTypedPage()
            }
        case 51: // Delete
            if hud.typed.isEmpty { advance(-1) } else { hud.typed.removeLast() }
        case 49: advance(modifiers.contains(.shift) ? -1 : 1) // Espaço
        case 124, 125, 121: advance(1) // → ↓ Page Down
        case 123, 126, 116: advance(-1) // ← ↑ Page Up
        case 115: go(to: 0) // Home
        case 119: go(to: (view.document?.pageCount ?? 1) - 1) // End
        default:
            switch characters {
            case "n": advance(1)
            case "p": advance(-1)
            case "b": setBlank(.black)
            case "w": setBlank(.white)
            default: return false
            }
        }
        return true
    }

    private func submitTypedPage() {
        let typed = hud.typed
        hud.typed = ""
        guard let number = Int(typed), let count = view.document?.pageCount, number >= 1, number <= count else {
            NSSound.beep()
            showHUD(for: 1.5)
            return
        }
        go(to: number - 1)
    }

    // MARK: Barra

    private func showHUD(for seconds: Double = 2) {
        guard hud.blank == nil else { return }
        if hudHost.isHidden || hudHost.alphaValue < 1 {
            hudHost.isHidden = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                hudHost.animator().alphaValue = 1
            }
        }
        hudTimer?.cancel()
        hudTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hideHUD()
        }
    }

    private func hideHUD() {
        hudTimer?.cancel()
        guard !hoveringHUD || hud.blank != nil, hud.typed.isEmpty || hud.blank != nil else { return }
        hud.hint = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.35
            hudHost.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // Escondida de vez, para não pegar os cliques que avançam a página.
                if let self, self.hudHost.alphaValue == 0 { self.hudHost.isHidden = true }
            }
        })
        if isRunning, window.isKeyWindow { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    private func hoverHUD(_ hovering: Bool) {
        hoveringHUD = hovering
        if hovering { hudTimer?.cancel() } else { showHUD() }
    }

    /// Visível agora, para o roteiro de verificação.
    var isHUDShown: Bool { !hudHost.isHidden && hudHost.alphaValue > 0 }
}

/// Estado da barra discreta da apresentação.
@MainActor
final class PresentationHUD: ObservableObject {
    enum Blank { case black, white }

    @Published var page = 1
    @Published var count = 1
    /// Número digitado para ir a uma página.
    @Published var typed = ""
    /// Mostra como sair, logo ao começar.
    @Published var hint = false
    @Published var blank: Blank?
}

/// ‹ 5 de 30 › Sair, sobre o slide, só quando o mouse se mexe.
struct PresentationOverlay: View {
    struct Actions {
        var previous: () -> Void = {}
        var next: () -> Void = {}
        var exit: () -> Void = {}
        var hover: (Bool) -> Void = { _ in }
    }

    @ObservedObject var hud: PresentationHUD
    let actions: Actions

    var body: some View {
        HStack(spacing: 2) {
            PDFRoundButton(symbol: "chevron.left", label: "Página anterior", action: actions.previous)
                .disabled(hud.page <= 1)
            Group {
                if hud.typed.isEmpty {
                    Text("\(hud.page) de \(hud.count)")
                } else {
                    Text("Ir para a página \(hud.typed)")
                        .foregroundStyle(MeridianTheme.accent)
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, 6)
            PDFRoundButton(symbol: "chevron.right", label: "Próxima página", action: actions.next)
                .disabled(hud.page >= hud.count)
            Rectangle().fill(Color.white.opacity(0.18)).frame(width: 0.5, height: 18).padding(.horizontal, 6)
            Button(action: actions.exit) {
                Text(hud.hint ? "Sair (Esc)" : "Sair")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.9))
            .help("Sair da apresentação (Esc)")
        }
        .padding(3)
        .pdfGlass(in: Capsule())
        .environment(\.colorScheme, .dark)
        .fixedSize()
        .padding(20) // Espaço para a sombra do vidro.
        .onHover(perform: actions.hover)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Apresentação, página \(hud.page) de \(hud.count)")
    }
}

/// Janela sem bordas que recebe o teclado; ⌘W também encerra a apresentação.
private final class PresentationWindow: NSWindow {
    var onClose: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performClose(_ sender: Any?) { onClose?() }
}

/// `PDFView` da apresentação: o clique avança (num link, segue o link), o botão direito volta, e a rolagem
/// troca uma página por gesto.
final class PresentationView: PDFView {
    var onKey: ((NSEvent) -> Bool)?
    var onAdvance: ((Int) -> Void)?
    var onMouseMove: (() -> Void)?
    var isBlank: (() -> Bool)?
    var onUnblank: (() -> Void)?

    private var followingLink = false
    private var scrollTotal: CGFloat = 0
    private var scrollUsed = false
    private var wheelPause = Date.distantPast

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        if isBlank?() == true {
            onUnblank?()
            return
        }
        if event.modifierFlags.contains(.control) {
            onAdvance?(-1)
            return
        }
        followingLink = hasLink(at: event)
        if followingLink { super.mouseDown(with: event) } else { onAdvance?(1) }
    }

    override func mouseDragged(with event: NSEvent) {
        if followingLink { super.mouseDragged(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        if followingLink { super.mouseUp(with: event) }
        followingLink = false
    }

    override func rightMouseDown(with event: NSEvent) {
        if isBlank?() == true { onUnblank?() } else { onAdvance?(-1) }
    }

    override func menu(for event: NSEvent) -> NSMenu? { nil }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseMove?()
    }

    override func scrollWheel(with event: NSEvent) {
        // A inércia depois do gesto não conta.
        guard event.momentumPhase.isEmpty else { return }
        let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        if event.phase.isEmpty {
            // Roda do mouse: uma página por giro, com uma pausa para um giro longo não pular várias.
            guard abs(delta) > 0.5, Date() > wheelPause else { return }
            wheelPause = Date().addingTimeInterval(0.3)
            onAdvance?(delta > 0 ? -1 : 1)
            return
        }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            scrollTotal = 0
            scrollUsed = false
        }
        guard !scrollUsed else { return }
        scrollTotal += delta
        if abs(scrollTotal) > 36 {
            scrollUsed = true
            onAdvance?(scrollTotal > 0 ? -1 : 1)
        }
    }

    private func hasLink(at event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false),
              let annotation = page.annotation(at: convert(point, to: page)) else { return false }
        return annotation.type == "Link" || annotation.action != nil || annotation.url != nil
    }
}
