import CoreServices
import Foundation

/// Avisa quando arquivos de uma pasta são criados, alterados, renomeados ou apagados, por qualquer app.
/// Subpastas e arquivos ocultos ficam de fora, e mudanças em rajada chegam juntas.
final class FolderWatcher: @unchecked Sendable {
    private static let latency: CFTimeInterval = 0.4

    private let folder: String
    private let queue = DispatchQueue(label: "Meridian.FolderWatcher", qos: .utility)
    private let onChange: @Sendable () -> Void
    private var stream: FSEventStreamRef?

    /// Uma sequência que recebe um valor a cada leva de mudanças e para de vigiar quando quem a percorre termina.
    static func changes(in folder: URL) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let watcher = FolderWatcher(folder: folder) { continuation.yield() }
            // Guardar o observador aqui o mantém vivo enquanto a sequência existir.
            continuation.onTermination = { _ in watcher.stop() }
            watcher.start()
        }
    }

    private init(folder: URL, onChange: @escaping @Sendable () -> Void) {
        // O sistema informa caminhos reais (/private/tmp), sem links simbólicos.
        self.folder = realpath(folder.path, nil).map { path in
            defer { free(path) }
            return String(cString: path)
        } ?? folder.path
        self.onChange = onChange
    }

    private func start() {
        queue.sync {
            var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                               retain: nil, release: nil, copyDescription: nil)
            let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
                guard let info, let paths = unsafeBitCast(paths, to: CFArray.self) as? [String] else { return }
                let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
                watcher.received(paths, flags: Array(UnsafeBufferPointer(start: flags, count: count)))
            }
            let options = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagWatchRoot
            guard let stream = FSEventStreamCreate(nil, callback, &context, [folder] as CFArray,
                                                   FSEventStreamEventId(kFSEventStreamEventIdSinceNow), Self.latency,
                                                   FSEventStreamCreateFlags(options)) else { return }
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
            self.stream = stream
        }
    }

    private func stop() {
        queue.async { [self] in
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    private func received(_ paths: [String], flags: [FSEventStreamEventFlags]) {
        // Com muitas mudanças de uma vez, o sistema pede uma releitura em vez de listar os arquivos.
        let rescan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
        let relevant = zip(paths, flags).contains { path, flags in
            if flags & rescan != 0 { return true }
            let path = path as NSString
            return path.deletingLastPathComponent == folder && !path.lastPathComponent.hasPrefix(".")
        }
        if relevant { onChange() }
    }
}
