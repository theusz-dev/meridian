import AppKit
import Combine
import SwiftUI

@MainActor
final class ViewerWindowController: NSWindowController, NSWindowDelegate {
    let model = ViewerModel()
    var onClose: ((NSWindow) -> Void)?
    private var titleSubscription: AnyCancellable?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1136, height: 733),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Meridian"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(srgbRed: 0.12, green: 0.125, blue: 0.14, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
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

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        model.detachWindow()
        onClose?(window)
    }
}
