import CoreGraphics
import Foundation

/// Desenha a capa de um PDF (a primeira página) com o Core Graphics, sem depender da thread principal.
enum PDFCover {
    struct Result {
        let image: CGImage
        /// Tamanho da página em pontos, já com a rotação aplicada.
        let pageSize: CGSize
        let pageCount: Int
    }

    enum Failure: Error {
        /// O arquivo não é um PDF legível ou não tem páginas.
        case unreadable
        /// O PDF pede senha para ser aberto.
        case locked
    }

    /// Renderiza a primeira página sobre fundo branco, com o lado maior medindo `maxPixel`.
    static func render(_ url: URL, maxPixel: Int) -> Swift.Result<Result, Failure> {
        guard let document = CGPDFDocument(url as CFURL) else { return .failure(.unreadable) }
        if document.isEncrypted && !document.isUnlocked {
            // PDFs com senha só de proprietário abrem com a senha vazia.
            _ = document.unlockWithPassword("")
            guard document.isUnlocked else { return .failure(.locked) }
        }
        guard document.numberOfPages > 0, let page = document.page(at: 1) else { return .failure(.unreadable) }

        let box = page.getBoxRect(.cropBox).standardized
        guard box.width > 0, box.height > 0 else { return .failure(.unreadable) }
        let turns = ((Int(page.rotationAngle) / 90) % 4 + 4) % 4
        let pageSize = turns.isMultiple(of: 2) ? box.size : CGSize(width: box.height, height: box.width)

        let scale = CGFloat(max(maxPixel, 1)) / max(pageSize.width, pageSize.height)
        let width = max(1, Int((pageSize.width * scale).rounded()))
        let height = max(1, Int((pageSize.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return .failure(.unreadable) }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: CGFloat(width) / pageSize.width, y: CGFloat(height) / pageSize.height)
        context.concatenate(orientation(turns: turns, box: box.size))
        context.translateBy(x: -box.minX, y: -box.minY)
        context.clip(to: box)
        context.drawPDFPage(page)

        guard let image = context.makeImage() else { return .failure(.unreadable) }
        return .success(Result(image: image, pageSize: pageSize, pageCount: document.numberOfPages))
    }

    /// Gira a página no sentido horário, como o leitor de PDF a exibe, mantendo-a no primeiro quadrante.
    private static func orientation(turns: Int, box: CGSize) -> CGAffineTransform {
        switch turns {
        case 1: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: box.width)
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: box.width, ty: box.height)
        case 3: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: box.height, ty: 0)
        default: .identity
        }
    }

    /// "1 pág.", "12 págs.", "1.204 págs."
    static func caption(pageCount: Int) -> String {
        pageCount == 1 ? "1 pág." : "\(pageCount.formatted(.number.locale(Locale(identifier: "pt_BR")))) págs."
    }
}
