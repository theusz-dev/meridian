import AVFoundation
import CoreGraphics

/// Salva um quadro do vídeo como imagem, na resolução original e na orientação em que aparece na tela.
enum VideoFrameExport {
    enum Failure: LocalizedError {
        case unreadable

        var errorDescription: String? { "Não foi possível ler este quadro do vídeo." }
    }

    /// Lê do arquivo o quadro exibido em `time` e o grava em `destination`.
    static func write(_ url: URL, at time: CMTime, format: CopyFormat, to destination: URL) async throws {
        try ImageLibrary.writeImage(try await frame(of: url, at: time), to: destination, format: format)
    }

    static func frame(of url: URL, at time: CMTime) async throws -> CGImage {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.unreadable }
        let (range, frameDuration) = try await track.load(.timeRange, .minFrameDuration)
        // No fim do vídeo, ou se o áudio for mais longo que a imagem, a tela mostra o último quadro.
        let step = frameDuration.isNumeric && frameDuration > .zero ? frameDuration : CMTime(value: 1, timescale: 30)
        let last = CMTimeMaximum(range.start, range.end - CMTimeMultiplyByRatio(step, multiplier: 1, divisor: 2))
        let target = CMTimeMinimum(CMTimeMaximum(time, range.start), last)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: target).image
    }

    /// Momento do quadro para o nome do arquivo, sem caracteres especiais: "0m06s48", "1h02m03s00".
    static func timeLabel(_ time: CMTime) -> String {
        let hundredths = time.isNumeric ? max(0, Int(time.seconds * 100)) : 0
        let seconds = hundredths / 100, hours = seconds / 3600
        let rest = String(format: "%02ds%02d", seconds % 60, hundredths % 100)
        return hours > 0 ? String(format: "%dh%02dm", hours, seconds % 3600 / 60) + rest : "\(seconds / 60)m" + rest
    }
}
