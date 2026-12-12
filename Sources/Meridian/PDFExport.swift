import CoreGraphics
import Foundation
import ImageIO

/// Exporta uma página do PDF como imagem, girada como na tela e sem o tema de leitura, que só vale para a tela.
enum PDFPageExport {
    /// Resoluções oferecidas, em pixels por polegada.
    static let resolutions = [72, 150, 300, 600]
    static let defaultResolution = 300
    /// Teto de pixels da imagem, para uma página enorme em alta resolução não esgotar a memória.
    private static let pixelLimit: CGFloat = 100_000_000

    enum Failure: LocalizedError {
        case unreadable

        var errorDescription: String? { "Não foi possível desenhar a página." }
    }

    /// Tamanho da imagem, em pixels, para uma página de `pageSize` pontos na resolução pedida.
    static func pixelSize(pageSize: CGSize, resolution: Int) -> CGSize {
        let scale = scale(pageSize: pageSize, resolution: resolution)
        return CGSize(width: max(1, (pageSize.width * scale).rounded()), height: max(1, (pageSize.height * scale).rounded()))
    }

    /// Pixels por ponto da página: a resolução pedida, ou menos se passar do teto de pixels.
    private static func scale(pageSize: CGSize, resolution: Int) -> CGFloat {
        let scale = CGFloat(resolution) / 72
        let area = pageSize.width * pageSize.height * scale * scale
        return area > pixelLimit ? (pixelLimit / max(pageSize.width * pageSize.height, 1)).squareRoot() : scale
    }

    /// Desenha a página (contada a partir de 0) e grava a imagem em `destination`. Lê o arquivo de novo, fora da
    /// thread principal, com a senha da sessão quando o PDF é protegido.
    static func write(_ url: URL, password: String?, page index: Int, turns: Int, resolution: Int,
                      format: CopyFormat, to destination: URL) throws {
        guard let document = CGPDFDocument(url as CFURL) else { throw Failure.unreadable }
        if document.isEncrypted && !document.isUnlocked {
            if !document.unlockWithPassword(""), let password { _ = document.unlockWithPassword(password) }
            guard document.isUnlocked else { throw Failure.unreadable }
        }
        guard let page = document.page(at: index + 1) else { throw Failure.unreadable }
        let pageSize = PDFCover.orientedSize(of: page, extraTurns: turns)
        let scale = scale(pageSize: pageSize, resolution: resolution)
        guard let image = PDFCover.draw(page, scale: scale, extraTurns: turns)?.image else { throw Failure.unreadable }
        // A resolução gravada faz a imagem sair no tamanho da página ao ser impressa ou posta num documento.
        let dpi = Double(scale * 72)
        try ImageLibrary.writeImage(image, to: destination, format: format,
                                    properties: [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi])
    }
}
