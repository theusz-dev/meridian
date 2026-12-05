import AppKit
import SwiftUI

@MainActor
final class LumeApplication: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let model = ViewerModel()
    private var window: NSWindow?
    private var pendingURL: URL?
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1136, height: 733),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Lume"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 480)
        window.backgroundColor = NSColor(srgbRed: 0.12, green: 0.125, blue: 0.14, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        let content = NSHostingView(rootView: ViewerView(model: model))
        content.safeAreaRegions = []
        window.contentView = content
        window.center()
        window.setFrameAutosaveName("Lume Main Window")
        window.makeKeyAndOrderFront(nil)
        self.window = window
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] in self?.handleKey($0) }
        if let url = pendingURL { model.open(url) }
        NSApp.activate()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if let window {
            window.makeKeyAndOrderFront(nil)
            model.open(url)
        } else {
            pendingURL = url
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard event.window === window, window?.attachedSheet == nil else { return event }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command && ["=", "+"].contains(event.charactersIgnoringModifiers ?? ""), model.preview != nil {
            model.changeCamera(.closer)
            return nil
        }
        if modifiers.isEmpty && event.keyCode == 53 {
            if model.cropMode {
                model.stopCrop()
                return nil
            }
            if model.isPhotoOnly {
                model.changeCamera(.fit)
                return nil
            }
        }
        guard modifiers.isEmpty, !(window?.firstResponder is NSTextView) else { return event }
        switch event.keyCode {
        case 123 where model.canGoBack: model.move(-1)
        case 124 where model.canGoForward: model.move(1)
        default: return event
        }
        return nil
    }

    private func installMenu() {
        let menu = NSMenu()
        let appMenu = section("Lume", in: menu)
        let about = NSMenuItem(title: "Sobre o Lume", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                               keyEquivalent: "")
        about.target = NSApp
        appMenu.addItem(about)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Ocultar Lume", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Ocultar outros", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Mostrar todos", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Encerrar Lume", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = section("Arquivo", in: menu)
        item("Abrir imagem…", #selector(openImage), "o", in: file)
        item("Abrir pasta…", #selector(openFolder), "o", modifiers: [.command, .shift], in: file)
        let recent = NSMenu(title: "Abrir recentes")
        recent.delegate = self
        let recentItem = NSMenuItem(title: "Abrir recentes", action: nil, keyEquivalent: "")
        file.addItem(recentItem)
        file.setSubmenu(recent, for: recentItem)
        file.addItem(.separator())
        item("Salvar cópia…", #selector(saveCopy), "s", modifiers: [.command, .shift], in: file)
        item("Mostrar no Finder", #selector(reveal), "r", modifiers: [.command, .shift], in: file)
        item("Atualizar pasta", #selector(refresh), "r", in: file)
        file.addItem(.separator())
        file.addItem(withTitle: "Fechar janela", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let edit = section("Editar", in: menu)
        edit.addItem(withTitle: "Recortar texto", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Colar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Selecionar tudo", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        item("Filtrar imagens", #selector(search), "f", in: edit)
        item("Recortar imagem", #selector(toggleCrop), "k", in: edit)
        item("Girar à esquerda", #selector(rotateLeft), "l", in: edit)
        item("Girar à direita", #selector(rotateRight), "l", modifiers: [.command, .shift], in: edit)

        let view = section("Visualizar", in: menu)
        item("Imagem anterior", #selector(previous), in: view)
        item("Próxima imagem", #selector(next), in: view)
        view.addItem(.separator())
        item("Ajustar à janela", #selector(fit), "0", in: view)
        item("Tamanho real", #selector(actual), "1", in: view)
        item("Aumentar zoom", #selector(zoomIn), "+", in: view)
        item("Diminuir zoom", #selector(zoomOut), "-", in: view)
        view.addItem(.separator())
        item("Mostrar barra lateral", #selector(toggleSidebar), "s", modifiers: [.command, .option], in: view)
        view.addItem(withTitle: "Entrar em tela cheia", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]

        let window = section("Janela", in: menu)
        window.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Trazer tudo para frente", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window
        NSApp.mainMenu = menu
    }

    private func section(_ title: String, in menu: NSMenu) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menu.addItem(item)
        let submenu = NSMenu(title: title)
        menu.setSubmenu(submenu, for: item)
        return submenu
    }

    @discardableResult
    private func item(_ title: String, _ action: Selector, _ key: String = "",
                      modifiers: NSEvent.ModifierFlags = .command, in menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
        menu.addItem(item)
        return item
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(previous): return model.canGoBack
        case #selector(next): return model.canGoForward
        case #selector(rotateLeft), #selector(rotateRight), #selector(saveCopy):
            return model.preview != nil && !model.saving
        case #selector(toggleCrop):
            item.title = model.cropMode ? "Cancelar recorte" : "Recortar imagem"
            return model.preview != nil && !model.saving
        case #selector(fit), #selector(actual), #selector(zoomIn), #selector(zoomOut): return model.preview != nil
        case #selector(refresh), #selector(reveal): return model.folder != nil
        case #selector(search): return model.folder != nil && !model.cropMode
        case #selector(toggleSidebar):
            item.title = model.sidebarVisible && !model.isPhotoOnly ? "Ocultar barra lateral" : "Mostrar barra lateral"
            return model.folder != nil
        default: return true
        }
    }

    @objc private func openImage() { window?.makeKeyAndOrderFront(nil); model.chooseImage() }
    @objc private func openFolder() { window?.makeKeyAndOrderFront(nil); model.chooseFolder() }
    @objc private func saveCopy() { model.saveCopy() }
    @objc private func reveal() { model.reveal() }
    @objc private func refresh() { model.refresh() }
    @objc private func search() { model.showSearch() }
    @objc private func previous() { model.move(-1) }
    @objc private func next() { model.move(1) }
    @objc private func toggleCrop() {
        window?.makeFirstResponder(nil)
        if model.cropMode { model.stopCrop() } else { model.startCrop() }
    }
    @objc private func rotateLeft() { model.rotate(-1) }
    @objc private func rotateRight() { model.rotate(1) }
    @objc private func fit() { model.changeCamera(.fit) }
    @objc private func actual() { model.changeCamera(.actual) }
    @objc private func zoomIn() { model.changeCamera(.closer) }
    @objc private func zoomOut() { model.changeCamera(.farther) }
    @objc private func toggleSidebar() { model.toggleSidebar() }

    @objc private func openRecent(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL {
            window?.makeKeyAndOrderFront(nil)
            model.open(url)
        }
    }

    @objc private func clearRecent() { NSDocumentController.shared.clearRecentDocuments(nil) }
}

extension LumeApplication: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let recent = NSDocumentController.shared.recentDocumentURLs
        for url in recent {
            let recentItem = item(url.lastPathComponent, #selector(openRecent(_:)), in: menu)
            recentItem.representedObject = url
            recentItem.toolTip = url.path
        }
        if !recent.isEmpty {
            menu.addItem(.separator())
            item("Limpar recentes", #selector(clearRecent), in: menu)
        }
    }
}

@main
enum Lume {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = LumeApplication()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}
