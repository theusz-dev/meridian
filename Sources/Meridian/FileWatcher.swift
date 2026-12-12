import Foundation

/// Avisa quando um arquivo muda no disco. Acompanha também a troca do arquivo por uma cópia nova com o
/// mesmo nome, como fazem o LaTeX e muitos editores ao salvar, junta as gravações em rajada num aviso só e
/// ignora eventos que não mudam a data nem o tamanho.
final class FileWatcher: @unchecked Sendable {
    private struct Signature: Equatable {
        let modified: Date?
        let size: Int?
        let inode: Int?
    }

    /// Tempo sem novas gravações antes do aviso, para não abrir um arquivo ainda pela metade.
    private static let settleDelay: TimeInterval = 0.5
    private static let reopenDelay: TimeInterval = 0.4
    /// Tentativas de voltar a vigiar depois que o arquivo some; depois disso ele é dado como apagado.
    private static let reopenLimit = 25

    private let path: String
    private let queue = DispatchQueue(label: "Meridian.FileWatcher", qos: .utility)
    private let onChange: @Sendable () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var signature: Signature?
    private var reopenAttempts = 0
    private var cancelled = false

    /// Uma sequência que recebe um valor a cada mudança e para de vigiar quando quem a percorre termina.
    static func changes(of url: URL) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let watcher = FileWatcher(path: url.path) { continuation.yield() }
            continuation.onTermination = { _ in watcher.cancel() }
            watcher.start()
        }
    }

    private init(path: String, onChange: @escaping @Sendable () -> Void) {
        self.path = path
        self.onChange = onChange
    }

    private func start() {
        queue.async { [self] in
            signature = readSignature()
            open(afterReplacement: false)
        }
    }

    private func cancel() {
        queue.async { [self] in
            cancelled = true
            pending?.cancel()
            source?.cancel()
            source = nil
        }
    }

    private func open(afterReplacement: Bool) {
        guard !cancelled, source == nil else { return }
        let descriptor = Darwin.open(path, O_EVTONLY)
        guard descriptor >= 0 else {
            // O arquivo pode estar no meio de uma troca; volta a tentar por alguns segundos.
            reopenAttempts += 1
            if reopenAttempts <= Self.reopenLimit {
                queue.asyncAfter(deadline: .now() + Self.reopenDelay) { [weak self] in self?.open(afterReplacement: true) }
            }
            return
        }
        reopenAttempts = 0
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                               eventMask: [.write, .extend, .delete, .rename], queue: queue)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            if !source.data.isDisjoint(with: [.delete, .rename]) {
                // O nome agora aponta para outro arquivo (ou para nenhum): passa a vigiar o novo.
                source.cancel()
                self.source = nil
                self.queue.asyncAfter(deadline: .now() + Self.reopenDelay) { [weak self] in self?.open(afterReplacement: true) }
            }
            self.scheduleCheck()
        }
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
        // A cópia nova pode ter terminado de ser gravada antes de voltarmos a vigiar.
        if afterReplacement { scheduleCheck() }
    }

    private func scheduleCheck() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.check() }
        pending = work
        queue.asyncAfter(deadline: .now() + Self.settleDelay, execute: work)
    }

    private func check() {
        guard !cancelled, let current = readSignature(), current != signature else { return }
        signature = current
        onChange()
    }

    /// Lido direto do disco a cada vez; o `URL` guardaria os valores da primeira leitura.
    private func readSignature() -> Signature? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return Signature(modified: attributes[.modificationDate] as? Date,
                         size: (attributes[.size] as? NSNumber)?.intValue,
                         inode: (attributes[.systemFileNumber] as? NSNumber)?.intValue)
    }
}
