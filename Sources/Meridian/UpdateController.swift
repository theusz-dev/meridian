import AppKit

#if canImport(Sparkle)
import Sparkle
#endif

@MainActor
final class UpdateController: NSObject, NSMenuItemValidation {
    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    #endif

    func start() {
        #if canImport(Sparkle)
        guard controller == nil,
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32,
              let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String, !feed.isEmpty else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        #endif
    }

    @objc func checkForUpdates(_ sender: Any?) {
        #if canImport(Sparkle)
        if let controller {
            controller.checkForUpdates(sender)
            return
        }
        #endif

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Atualizações indisponíveis nesta cópia"
        alert.informativeText = "Use uma versão oficial do Meridian com atualizações configuradas."
        alert.addButton(withTitle: "OK")
        if let window = NSApp.keyWindow, window.attachedSheet == nil, window.sheetParent == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    @objc func toggleAutomaticChecks(_ sender: NSMenuItem) {
        #if canImport(Sparkle)
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates.toggle()
        sender.state = updater.automaticallyChecksForUpdates ? .on : .off
        #endif
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleAutomaticChecks(_:)) {
            #if canImport(Sparkle)
            if let updater = controller?.updater {
                menuItem.state = updater.automaticallyChecksForUpdates ? .on : .off
                return true
            }
            #endif
            menuItem.state = .off
            return false
        }
        #if canImport(Sparkle)
        return controller?.updater.canCheckForUpdates ?? true
        #else
        return true
        #endif
    }
}
