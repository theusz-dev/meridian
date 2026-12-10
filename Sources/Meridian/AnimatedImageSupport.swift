import AppKit
import ImageIO
import QuartzCore

/// Quanto tempo cada quadro de uma imagem animada fica na tela e quantas vezes a animação toca.
struct AnimationTimeline: Sendable, Equatable {
    /// Atraso de cada quadro, em segundos, já ajustado por `AnimatedImage.normalizedDelay`.
    let delays: [TimeInterval]
    /// Quantas vezes a animação toca do início ao fim; 0 significa para sempre.
    let loopCount: Int

    var frameCount: Int { delays.count }
}

/// Leitura de imagens animadas (GIF, PNG animado, WebP animado, HEICS) pelo ImageIO.
/// Não depende do resto do app para poder ser verificada isoladamente.
enum AnimatedImage {
    /// Atraso usado quando o arquivo pede 0 ou até 10 ms, como fazem Safari, Chrome e Firefox.
    static let fallbackDelay: TimeInterval = 0.1
    /// Menor atraso aceito para os demais valores.
    static let minimumDelay: TimeInterval = 0.02

    private struct Format {
        let dictionary: CFString
        let unclampedDelay: CFString
        let delay: CFString
        let loopCount: CFString
    }

    /// Dicionários de propriedades que descrevem animações. O AVIS usa as mesmas chaves do HEICS.
    private static let formats = [
        Format(dictionary: kCGImagePropertyGIFDictionary, unclampedDelay: kCGImagePropertyGIFUnclampedDelayTime,
               delay: kCGImagePropertyGIFDelayTime, loopCount: kCGImagePropertyGIFLoopCount),
        Format(dictionary: kCGImagePropertyPNGDictionary, unclampedDelay: kCGImagePropertyAPNGUnclampedDelayTime,
               delay: kCGImagePropertyAPNGDelayTime, loopCount: kCGImagePropertyAPNGLoopCount),
        Format(dictionary: kCGImagePropertyWebPDictionary, unclampedDelay: kCGImagePropertyWebPUnclampedDelayTime,
               delay: kCGImagePropertyWebPDelayTime, loopCount: kCGImagePropertyWebPLoopCount),
        Format(dictionary: kCGImagePropertyHEICSDictionary, unclampedDelay: kCGImagePropertyHEICSUnclampedDelayTime,
               delay: kCGImagePropertyHEICSDelayTime, loopCount: kCGImagePropertyHEICSLoopCount),
        Format(dictionary: kCGImagePropertyAVISDictionary, unclampedDelay: kCGImagePropertyHEICSUnclampedDelayTime,
               delay: kCGImagePropertyHEICSDelayTime, loopCount: kCGImagePropertyHEICSLoopCount)
    ]

    private static let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary

    /// Número de quadros animados, ou 1 para imagens estáticas.
    /// `frameProperties` são as propriedades de um quadro que já foram lidas: só arquivos cujo quadro tem atraso
    /// chegam a contar os quadros, então JPEG, PNG estático e afins não custam nada a mais.
    static func frameCount(_ source: CGImageSource, frameProperties: [CFString: Any]) -> Int {
        guard format(of: frameProperties) != nil else { return 1 }
        return max(CGImageSourceGetCount(source), 1)
    }

    /// Atraso de cada quadro e contagem de repetições, ou `nil` se o arquivo não for uma animação.
    static func timeline(_ source: CGImageSource) -> AnimationTimeline? {
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return nil }
        var format: Format?
        var delays: [TimeInterval] = []
        delays.reserveCapacity(count)
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, sourceOptions) as? [CFString: Any] ?? [:]
            if format == nil { format = self.format(of: properties) }
            let values = format.flatMap { properties[$0.dictionary] as? [CFString: Any] } ?? [:]
            let raw = format.flatMap { (values[$0.unclampedDelay] as? Double) ?? (values[$0.delay] as? Double) }
            delays.append(normalizedDelay(raw))
        }
        guard let format else { return nil }
        let container = CGImageSourceCopyProperties(source, sourceOptions) as? [CFString: Any]
        let loops = (container?[format.dictionary] as? [CFString: Any])?[format.loopCount] as? Int ?? 0
        return AnimationTimeline(delays: delays, loopCount: max(loops, 0))
    }

    /// Aplica o mesmo mínimo dos navegadores: 0 ou até 10 ms viram 100 ms; nada fica abaixo de 20 ms.
    static func normalizedDelay(_ raw: Double?) -> TimeInterval {
        guard let raw, raw.isFinite, raw >= 0.011 else { return fallbackDelay }
        return max(raw, minimumDelay)
    }

    /// Quadro já composto (com o descarte dos anteriores aplicado), reduzido para caber em `maxPixel`.
    static func frame(_ source: CGImageSource, at index: Int, maxPixel: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixel, 1)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    static func source(_ url: URL) -> CGImageSource? {
        CGImageSourceCreateWithURL(url as CFURL, sourceOptions)
    }

    private static func format(of properties: [CFString: Any]) -> Format? {
        formats.first { format in
            guard let values = properties[format.dictionary] as? [CFString: Any] else { return false }
            return values[format.unclampedDelay] != nil || values[format.delay] != nil
        }
    }
}

/// Lê o arquivo e decodifica quadros fora da thread principal. Só é usado dentro da fila do reprodutor.
private final class AnimationDecoder: @unchecked Sendable {
    private let url: URL
    private let maxPixel: Int
    private var source: CGImageSource?

    init(url: URL, maxPixel: Int) {
        self.url = url
        self.maxPixel = maxPixel
    }

    func timeline() -> AnimationTimeline? {
        guard let source = openSource() else { return nil }
        return AnimatedImage.timeline(source)
    }

    func frame(at index: Int) -> CGImage? {
        guard let source = openSource() else { return nil }
        return autoreleasepool { AnimatedImage.frame(source, at: index, maxPixel: maxPixel) }
    }

    private func openSource() -> CGImageSource? {
        if source == nil { source = AnimatedImage.source(url) }
        return source
    }
}

/// Reproduz uma imagem animada entregando cada quadro na hora certa.
///
/// Escolhemos decodificar com `CGImageSource` em vez de `CGAnimateImageAtURLWithBlock`: assim os quadros saem
/// reduzidos ao tamanho de exibição, a memória fica limitada, a animação pode pausar e continuar do mesmo quadro
/// (no recorte ou com a janela escondida) e o mínimo de atraso segue o dos navegadores.
///
/// Memória: se todos os quadros decodificados couberem em `cacheBudget`, eles ficam guardados e cada um é decodificado
/// uma só vez; caso contrário, só o quadro atual e os próximos `lookahead` ficam na memória.
@MainActor
final class AnimatedImagePlayer {
    static let cacheBudget = 48 * 1024 * 1024
    static let lookahead = 3

    let url: URL
    /// Recebe cada quadro que deve aparecer na tela.
    var onFrame: ((CGImage) -> Void)?

    private let decoder: AnimationDecoder
    private let queue = DispatchQueue(label: "Meridian.AnimatedImagePlayer", qos: .userInitiated)
    private var timeline: AnimationTimeline?
    private var loadingTimeline = false
    private var unavailable = false
    private var frames: [Int: CGImage] = [:]
    private var requested: Set<Int> = []
    private var keepsAllFrames = false
    private var index = 0
    private var playsCompleted = 0
    private var finished = false
    private var isPlaying = false
    private var waitingForFrame = false
    private var shownAt: CFTimeInterval = 0
    private var timer: Timer?
    private var generation = 0

    init(url: URL, maxPixel: Int) {
        self.url = url
        decoder = AnimationDecoder(url: url, maxPixel: maxPixel)
    }

    /// Começa ou continua do quadro em que parou.
    func play() {
        guard !isPlaying, !unavailable else { return }
        isPlaying = true
        guard let timeline else {
            loadTimeline()
            return
        }
        guard timeline.frameCount > 1 else { return }
        showCurrentFrame(at: CACurrentMediaTime())
    }

    /// Para o relógio mantendo o quadro atual e os quadros já decodificados.
    func pause() {
        isPlaying = false
        waitingForFrame = false
        timer?.invalidate()
        timer = nil
    }

    /// Para de vez e libera os quadros.
    func stop() {
        pause()
        generation += 1
        frames.removeAll()
        requested.removeAll()
        onFrame = nil
    }

    private func loadTimeline() {
        guard !loadingTimeline else { return }
        loadingTimeline = true
        let generation = generation
        queue.async { [weak self, decoder] in
            let timeline = decoder.timeline()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.timelineLoaded(timeline, generation: generation) }
            }
        }
    }

    private func timelineLoaded(_ timeline: AnimationTimeline?, generation: Int) {
        guard generation == self.generation else { return }
        loadingTimeline = false
        guard let timeline, timeline.frameCount > 1 else {
            unavailable = true
            isPlaying = false
            return
        }
        self.timeline = timeline
        if isPlaying { showCurrentFrame(at: CACurrentMediaTime()) }
    }

    /// Mostra o quadro atual se já estiver pronto; senão espera a decodificação terminar.
    private func showCurrentFrame(at time: CFTimeInterval) {
        prefetch()
        guard let frame = frames[index] else {
            waitingForFrame = true
            return
        }
        waitingForFrame = false
        shownAt = time
        onFrame?(frame)
        scheduleNextFrame()
    }

    private func scheduleNextFrame() {
        guard isPlaying, !finished, let timeline else { return }
        timer?.invalidate()
        let now = CACurrentMediaTime()
        var due = shownAt + timeline.delays[index]
        // Depois de um engasgo longo, recomeça a contar em vez de correr para alcançar o relógio.
        if now - due > 0.25 { due = now }
        shownAt = due
        let timer = Timer(timeInterval: max(due - now, 0), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func advance() {
        timer = nil
        guard isPlaying, let timeline else { return }
        var next = index + 1
        if next == timeline.frameCount {
            playsCompleted += 1
            if timeline.loopCount > 0 && playsCompleted >= timeline.loopCount {
                // Terminou as repetições pedidas: fica no último quadro, como os navegadores.
                finished = true
                return
            }
            next = 0
        }
        index = next
        showCurrentFrame(at: shownAt)
    }

    private func prefetch() {
        guard let timeline else { return }
        let count = timeline.frameCount
        let wanted = (0...Self.lookahead).map { (index + $0) % count }
        if !keepsAllFrames {
            let keep = Set(wanted)
            frames = frames.filter { keep.contains($0.key) }
        }
        for frameIndex in wanted where frames[frameIndex] == nil && !requested.contains(frameIndex) {
            requested.insert(frameIndex)
            let generation = generation
            queue.async { [weak self, decoder] in
                let frame = decoder.frame(at: frameIndex)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.frameDecoded(frame, at: frameIndex, generation: generation) }
                }
            }
        }
    }

    private func frameDecoded(_ frame: CGImage?, at frameIndex: Int, generation: Int) {
        guard generation == self.generation, let timeline else { return }
        requested.remove(frameIndex)
        guard let frame else {
            // Quadro ilegível: pula para o seguinte para a animação não travar.
            if waitingForFrame && frameIndex == index && isPlaying {
                waitingForFrame = false
                shownAt = CACurrentMediaTime()
                scheduleNextFrame()
            }
            return
        }
        keepsAllFrames = frame.bytesPerRow * frame.height * timeline.frameCount <= Self.cacheBudget
        frames[frameIndex] = frame
        if waitingForFrame && frameIndex == index && isPlaying {
            showCurrentFrame(at: CACurrentMediaTime())
        }
    }
}
