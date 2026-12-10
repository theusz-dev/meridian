import AppKit
import UniformTypeIdentifiers

@MainActor
final class MeridianApplication: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let frameName = "Meridian Main Window"
    private let updates = UpdateController()
    private var viewers: [ObjectIdentifier: ViewerWindowController] = [:]
    private var pendingURLs: [URL] = []
    private var ready = false
    private var changingDefaultViewer = false
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let icon = MeridianTheme.icon {
            NSApp.applicationIconImage = icon
        }
        installMenu()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] in self?.handleKey($0) }
        ready = true
        if pendingURLs.isEmpty {
            newWindow()
        } else {
            openWindows(pendingURLs, policy: .reuseEmpty)
            pendingURLs.removeAll()
        }
        NSApp.activate()
        updates.start()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if ready {
            openWindows(urls, policy: .reuseEmpty)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if viewers.isEmpty {
            newWindow()
        } else if !flag, let window = (activeViewer ?? viewers.values.first)?.window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    private func viewer(for window: NSWindow?) -> ViewerWindowController? {
        window.flatMap { viewers[ObjectIdentifier($0)] }
    }

    private var activeViewer: ViewerWindowController? {
        viewer(for: NSApp.keyWindow) ?? viewer(for: NSApp.mainWindow)
            ?? NSApp.orderedWindows.lazy.compactMap { self.viewer(for: $0) }.first
    }

    private func makeViewer(relativeTo source: ViewerWindowController?) -> ViewerWindowController {
        let viewer = ViewerWindowController()
        let window = viewer.window!
        viewer.place(relativeTo: source?.window)
        if viewers.isEmpty {
            window.setFrameUsingName(frameName)
            window.setFrameAutosaveName(frameName)
        }
        viewer.onClose = { [weak self] window in
            self?.viewers.removeValue(forKey: ObjectIdentifier(window))
        }
        viewer.model.onOpenWindows = { [weak self, weak viewer] urls, policy in
            guard let viewer else { return }
            self?.openWindows(urls, policy: policy, relativeTo: viewer)
        }
        viewers[ObjectIdentifier(window)] = viewer
        return viewer
    }

    private func openWindows(_ urls: [URL], policy: OpenWindowPolicy, relativeTo source: ViewerWindowController? = nil) {
        var reference = source ?? activeViewer
        for (index, url) in urls.enumerated() {
            let viewer: ViewerWindowController
            if index == 0, policy == .reuseEmpty, let empty = reference,
               empty.model.folder == nil, !empty.model.opening,
               source != nil || empty.window?.attachedSheet == nil {
                viewer = empty
            } else {
                viewer = makeViewer(relativeTo: reference)
            }
            viewer.model.open(url)
            viewer.window?.makeKeyAndOrderFront(nil)
            reference = viewer
        }
    }

    private var tilingPair: (primary: NSWindow, other: NSWindow, area: CGRect)? {
        guard let primary = activeViewer?.window, let screen = primary.screen, canTile(primary),
              let other = NSApp.orderedWindows.first(where: {
                  $0 !== primary && viewer(for: $0) != nil && canTile($0)
              }) else { return nil }
        let area = screen.visibleFrame
        guard (area.width - 8) / 2 >= max(primary.minSize.width, other.minSize.width),
              area.height >= max(primary.minSize.height, other.minSize.height) else { return nil }
        return (primary, other, area)
    }

    private func canTile(_ window: NSWindow) -> Bool {
        window.isVisible && !window.isMiniaturized && !window.styleMask.contains(.fullScreen) && window.attachedSheet == nil
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard let window = event.window, let model = viewer(for: window)?.model,
              window.attachedSheet == nil else { return event }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command && ["=", "+"].contains(event.charactersIgnoringModifiers ?? ""), model.canZoom {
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
            if model.usesSidebarOverlay && model.isSidebarShown {
                model.closeSidebarOverlay()
                return nil
            }
        }
        if !(window.firstResponder is NSTextView), !model.cropMode, let handler = model.mediaKeyHandler, handler(event) {
            return nil
        }
        guard modifiers.isEmpty, !(window.firstResponder is NSTextView) else { return event }
        switch event.keyCode {
        case 123 where model.canGoBack: model.move(-1)
        case 124 where model.canGoForward: model.move(1)
        default: return event
        }
        return nil
    }

    private func installMenu() {
        let menu = NSMenu()
        let appMenu = section("Meridian", in: menu)
        let about = NSMenuItem(title: "Sobre o Meridian", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                               keyEquivalent: "")
        about.target = NSApp
        appMenu.addItem(about)
        appMenu.addItem(.separator())
        item("Usar como visualizador padrão…", #selector(setDefaultViewer), in: appMenu)
        let check = appMenu.addItem(withTitle: "Buscar atualizações…",
                                    action: #selector(UpdateController.checkForUpdates(_:)), keyEquivalent: "")
        check.target = updates
        let automaticChecks = appMenu.addItem(withTitle: "Buscar atualizações automaticamente",
                                               action: #selector(UpdateController.toggleAutomaticChecks(_:)), keyEquivalent: "")
        automaticChecks.target = updates
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Ocultar Meridian", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Ocultar outros", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Mostrar todos", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Encerrar Meridian", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = section("Arquivo", in: menu)
        item("Nova janela", #selector(newWindow), "n", in: file)
        item("Abrir arquivos…", #selector(openImage), "o", in: file)
        item("Abrir pasta…", #selector(openFolder), "o", modifiers: [.command, .shift], in: file)
        let recent = NSMenu(title: "Abrir recentes")
        recent.delegate = self
        let recentItem = NSMenuItem(title: "Abrir recentes", action: nil, keyEquivalent: "")
        file.addItem(recentItem)
        file.setSubmenu(recent, for: recentItem)
        file.addItem(.separator())
        item("Abrir arquivo atual em nova janela", #selector(duplicateImage), "n", modifiers: [.command, .shift], in: file)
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
        item("Filtrar arquivos", #selector(search), "f", in: edit)
        item("Recortar imagem", #selector(toggleCrop), "k", in: edit)
        item("Girar à esquerda", #selector(rotateLeft), "l", in: edit)
        item("Girar à direita", #selector(rotateRight), "l", modifiers: [.command, .shift], in: edit)

        let view = section("Visualizar", in: menu)
        item("Arquivo anterior", #selector(previous), in: view)
        item("Próximo arquivo", #selector(next), in: view)
        view.addItem(.separator())
        item("Ajustar à janela", #selector(fit), "0", in: view)
        item("Ajustar janela à foto", #selector(fitWindow), "0", modifiers: [.command, .option], in: view)
        item("Tamanho real", #selector(actual), "1", in: view)
        item("Aumentar zoom", #selector(zoomIn), "+", in: view)
        item("Diminuir zoom", #selector(zoomOut), "-", in: view)
        view.addItem(.separator())
        item("Mostrar lista de arquivos", #selector(toggleSidebar), "s", modifiers: [.command, .option], in: view)
        view.addItem(withTitle: "Entrar em tela cheia", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]

        let window = section("Janela", in: menu)
        window.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Trazer tudo para frente", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        item("Colocar duas janelas lado a lado", #selector(tileWindows), "t", modifiers: [.command, .option], in: window)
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
        let model = activeViewer?.model
        switch item.action {
        case #selector(setDefaultViewer): return !changingDefaultViewer
        case #selector(previous): return model?.canGoBack == true
        case #selector(next): return model?.canGoForward == true
        case #selector(rotateLeft), #selector(rotateRight): return model?.canRotate == true
        case #selector(saveCopy): return model?.canSaveCopy == true
        case #selector(toggleCrop):
            item.title = model?.cropMode == true ? "Cancelar recorte" : "Recortar imagem"
            return model?.canCrop == true
        case #selector(fit), #selector(actual), #selector(zoomIn), #selector(zoomOut): return model?.canZoom == true
        case #selector(fitWindow): return model?.canFitWindow == true
        case #selector(refresh), #selector(reveal): return model?.folder != nil
        case #selector(search): return model?.folder != nil && model?.cropMode == false
        case #selector(toggleSidebar):
            item.title = model?.isSidebarShown == true ? "Ocultar lista de arquivos" : "Mostrar lista de arquivos"
            return model?.folder != nil
        case #selector(duplicateImage): return model?.current != nil
        case #selector(tileWindows): return tilingPair != nil
        default: return true
        }
    }

    @objc private func setDefaultViewer() {
        guard !changingDefaultViewer else { return }
        let bundle = Bundle.main
        let documentTypes = bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        let declared = documentTypes.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }.compactMap { UTType($0) }
        let typesByKind = Dictionary(grouping: declared) { type -> MediaKind? in
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .movie) { return .video }
            if type.conforms(to: .pdf) { return .pdf }
            return nil
        }
        let kinds = MediaKind.allCases.filter { typesByKind[$0]?.isEmpty == false }
        guard !kinds.isEmpty else {
            showDefaultViewerResult("Visualizador padrão indisponível nesta cópia",
                                    message: "Abra o aplicativo Meridian na pasta Aplicativos e tente novamente.",
                                    style: .warning)
            return
        }

        let workspace = NSWorkspace.shared
        let appURL = bundle.bundleURL.resolvingSymlinksInPath()
        func isDefault(_ type: UTType) -> Bool {
            workspace.urlForApplication(toOpen: type)?.resolvingSymlinksInPath() == appURL
        }
        let current = Set(kinds.filter { kind in typesByKind[kind]?.allSatisfy(isDefault) == true })

        let alert = NSAlert()
        alert.messageText = "Usar o Meridian como visualizador padrão"
        alert.informativeText = "Escolha quais arquivos devem abrir no Meridian com um clique duplo no Finder."
        alert.addButton(withTitle: "Definir")
        alert.addButton(withTitle: "Cancelar")
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        var boxes: [(MediaKind, NSButton)] = []
        for kind in kinds {
            let box = NSButton(checkboxWithTitle: Self.defaultViewerTitle(kind), target: nil, action: nil)
            // Sem nenhuma categoria definida, sugere fotos e vídeos; o PDF fica a critério de quem usa.
            let suggested = current.isEmpty ? kind != .pdf : current.contains(kind)
            box.state = suggested ? .on : .off
            stack.addArrangedSubview(box)
            boxes.append((kind, box))
        }
        let note = NSTextField(wrappingLabelWithString: "Para voltar a usar outro app, use Obter Informações › Abrir com › Alterar Tudo… no Finder.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 280
        stack.addArrangedSubview(note)
        stack.frame = CGRect(origin: .zero, size: stack.fittingSize)
        alert.accessoryView = stack

        let apply = { [weak self] (response: NSApplication.ModalResponse) in
            guard response == .alertFirstButtonReturn, let self else { return }
            let chosen = boxes.filter { $0.1.state == .on }.map(\.0)
            guard !chosen.isEmpty else { return }
            self.applyDefaultViewer(for: chosen, types: typesByKind, appURL: appURL)
        }
        if let window = NSApp.keyWindow, window.attachedSheet == nil, window.sheetParent == nil {
            alert.beginSheetModal(for: window, completionHandler: apply)
        } else {
            apply(alert.runModal())
        }
    }

    private static func defaultViewerTitle(_ kind: MediaKind) -> String {
        switch kind {
        case .image: "Imagens (JPG, PNG, HEIC, RAW e outras)"
        case .video: "Vídeos (MP4, MOV e M4V)"
        case .pdf: "Documentos PDF"
        }
    }

    private func applyDefaultViewer(for kinds: [MediaKind], types: [MediaKind?: [UTType]], appURL: URL) {
        changingDefaultViewer = true
        Task {
            defer { changingDefaultViewer = false }
            let workspace = NSWorkspace.shared
            var pendingFormats: [String] = []
            for type in kinds.flatMap({ types[$0] ?? [] }) {
                if workspace.urlForApplication(toOpen: type)?.resolvingSymlinksInPath() == appURL { continue }
                do {
                    try await workspace.setDefaultApplication(at: appURL, toOpen: type)
                } catch {
                    pendingFormats.append(type.preferredFilenameExtension?.uppercased() ?? type.identifier)
                }
            }

            let names = ListFormatter.localizedString(byJoining: kinds.map { $0.categoryTitle.lowercased() })
            if pendingFormats.isEmpty {
                showDefaultViewerResult("Meridian é o visualizador padrão",
                                        message: "Os arquivos desta escolha (\(names)) abrem no Meridian com um clique duplo no Finder.",
                                        style: .informational)
            } else {
                let formats = pendingFormats.joined(separator: ", ")
                showDefaultViewerResult("Configuração de visualizador padrão incompleta",
                                        message: "Formatos pendentes: \(formats). Tente novamente ou use Obter Informações › Abrir com › Alterar Tudo… no Finder.",
                                        style: .warning)
            }
        }
    }

    private func showDefaultViewerResult(_ title: String, message: String, style: NSAlert.Style) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window = NSApp.keyWindow, window.attachedSheet == nil, window.sheetParent == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    @objc private func newWindow() {
        makeViewer(relativeTo: activeViewer).window?.makeKeyAndOrderFront(nil)
    }

    private func viewerForPicker() -> ViewerWindowController {
        if let activeViewer { return activeViewer }
        let viewer = makeViewer(relativeTo: nil)
        viewer.window?.makeKeyAndOrderFront(nil)
        return viewer
    }

    @objc private func openImage() { viewerForPicker().model.chooseImage() }
    @objc private func openFolder() { viewerForPicker().model.chooseFolder() }
    @objc private func duplicateImage() {
        if let model = activeViewer?.model, let current = model.current { model.openInNewWindow(current.url) }
    }
    @objc private func saveCopy() { activeViewer?.model.saveCopy() }
    @objc private func reveal() { activeViewer?.model.reveal() }
    @objc private func refresh() { activeViewer?.model.refresh() }
    @objc private func search() { activeViewer?.model.showSearch() }
    @objc private func previous() { activeViewer?.model.move(-1) }
    @objc private func next() { activeViewer?.model.move(1) }
    @objc private func toggleCrop() {
        guard let viewer = activeViewer else { return }
        viewer.window?.makeFirstResponder(nil)
        if viewer.model.cropMode { viewer.model.stopCrop() } else { viewer.model.startCrop() }
    }
    @objc private func rotateLeft() { activeViewer?.model.rotate(-1) }
    @objc private func rotateRight() { activeViewer?.model.rotate(1) }
    @objc private func fit() { activeViewer?.model.changeCamera(.fit) }
    @objc private func fitWindow() { activeViewer?.model.fitWindowToImage() }
    @objc private func actual() { activeViewer?.model.changeCamera(.actual) }
    @objc private func zoomIn() { activeViewer?.model.changeCamera(.closer) }
    @objc private func zoomOut() { activeViewer?.model.changeCamera(.farther) }
    @objc private func toggleSidebar() { activeViewer?.model.toggleSidebar() }

    @objc private func tileWindows() {
        guard let (primary, other, area) = tilingPair else { return }
        let gap: CGFloat = 8
        let width = floor((area.width - gap) / 2)
        primary.setFrame(CGRect(x: area.minX, y: area.minY, width: width, height: area.height), display: true)
        other.setFrame(CGRect(x: area.minX + width + gap, y: area.minY,
                              width: area.width - width - gap, height: area.height), display: true)
    }

    @objc private func openRecent(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { openWindows([url], policy: .reuseEmpty) }
    }

    @objc private func clearRecent() { NSDocumentController.shared.clearRecentDocuments(nil) }
}

extension MeridianApplication: NSMenuDelegate {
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
enum Meridian {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = MeridianApplication()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}
