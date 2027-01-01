import AVFoundation
import SwiftUI

/// Suporte a vídeo: capa, metadados e visualizador. A reprodução fica em `VideoPlayback`.
enum VideoMedia {
    static let capabilities = MediaCapabilities(zoom: false, rotate: false, crop: false, saveCopy: false, fitWindow: true)

    /// Capa do vídeo, com `pixels` na resolução natural já orientada e `caption` com a duração.
    /// Bloqueia a thread atual enquanto o AVFoundation carrega o arquivo; chame fora da principal.
    static func preview(_ entry: MediaEntry, maxPixel: Int) -> ImagePreview? {
        let url = entry.url
        let side = max(maxPixel, 1)
        if let poster = VideoBlocking.run(timeout: 15, { await poster(for: url, maxPixel: side) }) {
            return poster
        }
        // Arquivo que o AVFoundation não decodifica: a capa do Quick Look ainda identifica o arquivo.
        return QuickLookPreview.make(entry, maxPixel: maxPixel)
    }

    private static func poster(for url: URL, maxPixel: Int) async -> ImagePreview? {
        let asset = AVURLAsset(url: url)
        do {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
            let (naturalSize, transform, descriptions) = try await track.load(.naturalSize, .preferredTransform,
                                                                              .formatDescriptions)
            let duration = try await asset.load(.duration)
            let oriented = CGRect(origin: .zero, size: naturalSize).applying(transform).size
            let pixels = CGSize(width: abs(oriented.width).rounded(), height: abs(oriented.height).rounded())
            guard pixels.width > 0, pixels.height > 0 else { return nil }

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

            let seconds = duration.isNumeric ? duration.seconds : 0
            var image = try await generator.image(at: .zero).image
            // Muitos vídeos começam com um quadro preto: nesse caso tenta um quadro a 10% da duração.
            if seconds > 1, let start = brightness(of: image), start < 0.06 {
                let later = CMTime(seconds: min(seconds * 0.1, 60), preferredTimescale: 600)
                if let other = try? await generator.image(at: later).image,
                   let lighter = brightness(of: other), lighter > start {
                    image = other
                }
            }
            let codec = descriptions.first.flatMap { codecName(CMFormatDescriptionGetMediaSubType($0)) }
            let container = url.pathExtension.uppercased()
            let format = [container, codec].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return ImagePreview(image: image, pixels: pixels, format: format.isEmpty ? "Vídeo" : format,
                                caption: seconds > 0 ? timeText(seconds) : nil)
        } catch {
            return nil
        }
    }

    /// Luminância média de 0 a 1, calculada numa redução de 8×8 pixels.
    private static func brightness(of image: CGImage) -> Double? {
        let side = 8
        var bytes = [UInt8](repeating: 0, count: side * side)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.linearGray),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: space,
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        return Double(bytes.reduce(0) { $0 + Int($1) }) / Double(bytes.count * 255)
    }

    private static func codecName(_ code: FourCharCode) -> String? {
        switch code {
        case kCMVideoCodecType_H264, 0x61766333 /* avc3 */: "H.264"
        case kCMVideoCodecType_HEVC, 0x68657631 /* hev1 */: "HEVC"
        case kCMVideoCodecType_HEVCWithAlpha: "HEVC com alfa"
        case kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes422,
             kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes422LT,
             kCMVideoCodecType_AppleProRes422Proxy, kCMVideoCodecType_AppleProRes4444XQ: "ProRes"
        case kCMVideoCodecType_AppleProResRAW, kCMVideoCodecType_AppleProResRAWHQ: "ProRes RAW"
        case kCMVideoCodecType_AV1: "AV1"
        case kCMVideoCodecType_VP9: "VP9"
        case kCMVideoCodecType_MPEG4Video: "MPEG-4"
        case kCMVideoCodecType_MPEG2Video: "MPEG-2"
        case kCMVideoCodecType_H263: "H.263"
        case kCMVideoCodecType_JPEG, kCMVideoCodecType_JPEG_OpenDML: "Motion JPEG"
        default: nil
        }
    }

    /// Tempo no formato dos reprodutores: "0:06", "12:34", "1:02:03".
    static func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600, minutes = total % 3600 / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    /// Tempo por extenso para o VoiceOver, como "1 minuto e 2 segundos".
    static func spokenTime(_ seconds: Double) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded())) : 0
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: "pt_BR")
        formatter.calendar = calendar
        formatter.unitsStyle = .full
        formatter.allowedUnits = total >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        formatter.zeroFormattingBehavior = .dropLeading
        return formatter.string(from: TimeInterval(total)) ?? timeText(seconds)
    }
}

/// Executa trabalho assíncrono e espera o resultado na thread atual, com limite de tempo.
enum VideoBlocking {
    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Value?
        var value: Value? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    static func run<Value>(timeout: TimeInterval, _ work: @escaping @Sendable () async -> Value?) -> Value? {
        let done = DispatchSemaphore(value: 0)
        let box = Box<Value>()
        let task = Task.detached(priority: .userInitiated) {
            box.value = await work()
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            task.cancel()
            return nil
        }
        return box.value
    }
}

/// Visualizador de vídeo exibido no lugar do `ImageCanvas`. É recriado a cada arquivo.
struct VideoStage: View {
    @ObservedObject var model: ViewerModel
    let entry: MediaEntry
    let preview: ImagePreview
    let isCurrent: Bool

    var body: some View {
        VideoStageContent(playback: model.video, entry: entry, preview: preview, saveFrame: model.saveVideoFrame)
            .onAppear { if isCurrent { activate() } }
            .onChange(of: isCurrent) { _, current in current ? activate() : deactivate() }
            .onDisappear(perform: deactivate)
    }

    private func activate() {
        model.video.open(entry.url)
        model.video.installKeys(on: model)
    }

    private func deactivate() {
        model.video.close(entry.url)
        model.video.removeKeys(from: model)
    }
}

/// Separa o que observa `VideoPlayback` do restante, para que só esta parte se atualize com a reprodução.
private struct VideoStageContent: View {
    @ObservedObject var playback: VideoPlayback
    let entry: MediaEntry
    let preview: ImagePreview
    let saveFrame: () -> Void
    @State private var ready = false

    private var isActive: Bool { playback.url == entry.url }

    private var aspect: CGFloat {
        let size = preview.pixels.width > 0 && preview.pixels.height > 0
            ? preview.pixels : CGSize(width: preview.image.width, height: preview.image.height)
        return size.width / max(size.height, 1)
    }

    var body: some View {
        ZStack {
            VideoPlayerSurface(
                player: isActive ? playback.player : nil,
                onReadyChange: { ready = $0 },
                onClick: { if isActive { playback.togglePlay() } },
                onDoubleClick: { window in
                    // O primeiro clique já alternou a reprodução; desfaz antes de mudar a tela cheia.
                    if isActive { playback.togglePlay() }
                    window.toggleFullScreen(nil)
                },
                onSaveFrame: isActive && playback.isLoaded ? saveFrame : nil,
                onWindowClose: { playback.close(entry.url) }
            )
            .aspectRatio(aspect, contentMode: .fit)
            .accessibilityHidden(true)

            // A capa cobre o player até o primeiro quadro estar pronto, para não piscar.
            if !ready || !isActive {
                PosterStage(preview: preview)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            if isActive && playback.failed {
                Label("Não foi possível reproduzir este vídeo", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MeridianTheme.accent)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .videoGlass(in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vídeo \(entry.name)")
        .accessibilityValue(playback.isPlaying && isActive ? "Reproduzindo" : "Pausado")
        .accessibilityAction(named: playback.isPlaying ? "Pausar" : "Reproduzir") {
            if isActive { playback.togglePlay() }
        }
    }
}
