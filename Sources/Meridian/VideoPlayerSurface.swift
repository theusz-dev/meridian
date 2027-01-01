import AVKit
import SwiftUI

/// `AVPlayerView` sem controles próprios e com fundo transparente. Avisa quando o primeiro quadro
/// está pronto, repassa cliques e para o vídeo quando a janela fecha.
struct VideoPlayerSurface: NSViewRepresentable {
    let player: AVPlayer?
    let onReadyChange: (Bool) -> Void
    let onClick: () -> Void
    let onDoubleClick: (NSWindow) -> Void
    /// `nil` enquanto não há quadro para salvar.
    let onSaveFrame: (() -> Void)?
    let onWindowClose: () -> Void

    func makeNSView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.allowsVideoFrameAnalysis = false
        view.allowsPictureInPicturePlayback = false
        view.showsFullScreenToggleButton = false
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: SurfaceView, context: Context) {
        view.onReadyChange = onReadyChange
        view.onClick = onClick
        view.onDoubleClick = onDoubleClick
        view.onSaveFrame = onSaveFrame
        view.onWindowClose = onWindowClose
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: SurfaceView, coordinator: ()) {
        view.player = nil
        view.onWindowClose = nil
    }

    final class SurfaceView: AVPlayerView {
        var onReadyChange: ((Bool) -> Void)?
        var onClick: (() -> Void)?
        var onDoubleClick: ((NSWindow) -> Void)?
        var onSaveFrame: (() -> Void)?
        var onWindowClose: (() -> Void)?
        private var closeObserver: NSObjectProtocol?
        private var readinessTimer: Timer?
        private var reportedReady = false

        override var player: AVPlayer? {
            didSet { if player !== oldValue { watchReadiness() } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
        }

        /// Acompanha `isReadyForDisplay` por consulta curta, não por KVO: o `AVPlayerView` troca a camada
        /// interna quando o player muda, e um observador nela derruba o app ao ser liberada.
        private func watchReadiness() {
            readinessTimer?.invalidate()
            readinessTimer = nil
            report(isReadyForDisplay)
            guard player != nil, !reportedReady else { return }
            let started = Date()
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, self.player != nil, Date().timeIntervalSince(started) < 20 else {
                        timer.invalidate()
                        return
                    }
                    self.report(self.isReadyForDisplay)
                    if self.reportedReady { timer.invalidate() }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            readinessTimer = timer
        }

        private func report(_ ready: Bool) {
            guard ready != reportedReady else { return }
            reportedReady = ready
            onReadyChange?(ready)
        }

        required init?(coder: NSCoder) {
            fatalError("Criada apenas por código.")
        }

        // Cliques vão para esta view, não para as subviews internas do AVKit.
        override func hitTest(_ point: NSPoint) -> NSView? {
            super.hitTest(point) == nil ? nil : self
        }

        override func mouseDown(with event: NSEvent) {
            switch event.clickCount {
            case 1: onClick?()
            case 2: if let window { onDoubleClick?(window) }
            default: break
            }
        }

        override func rightMouseDown(with event: NSEvent) {
            guard onSaveFrame != nil else { return }
            let menu = NSMenu()
            menu.addItem(withTitle: "Salvar quadro como imagem…", action: #selector(saveFrame), keyEquivalent: "").target = self
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }

        @objc private func saveFrame() { onSaveFrame?() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
            closeObserver = nil
            guard let window else { return }
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                   object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.player?.pause()
                    self?.onWindowClose?()
                }
            }
        }

        deinit {
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        }
    }
}
