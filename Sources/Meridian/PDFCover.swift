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
        guard document.numberOfPages > 0, let page = document.page(at: 1),
              let drawing = draw(page, maxPixel: maxPixel) else { return .failure(.unreadable) }
        return .success(Result(image: drawing.image, pageSize: drawing.pageSize, pageCount: document.numberOfPages))
    }

    /// Desenha uma página sobre fundo branco, girada como o leitor a exibe, com o lado maior medindo `maxPixel`.
    /// `extraTurns` soma quartos de volta no sentido horário ao giro gravado no arquivo, como o giro na tela.
    static func draw(_ page: CGPDFPage, maxPixel: Int, extraTurns: Int = 0) -> (image: CGImage, pageSize: CGSize)? {
        let size = orientedSize(of: page, extraTurns: extraTurns)
        guard size.width > 0, size.height > 0 else { return nil }
        return draw(page, scale: CGFloat(max(maxPixel, 1)) / max(size.width, size.height), extraTurns: extraTurns)
    }

    /// Tamanho da página em pontos, girada como o leitor a exibe.
    static func orientedSize(of page: CGPDFPage, extraTurns: Int = 0) -> CGSize {
        let box = page.getBoxRect(.cropBox).standardized
        return turns(of: page, extraTurns: extraTurns).isMultiple(of: 2) ? box.size : CGSize(width: box.height, height: box.width)
    }

    private static func turns(of page: CGPDFPage, extraTurns: Int) -> Int {
        ((Int(page.rotationAngle) / 90 + extraTurns) % 4 + 4) % 4
    }

    /// Desenha a página com `scale` pixels por ponto; cada lado mede o tamanho da página vezes a escala, arredondado.
    static func draw(_ page: CGPDFPage, scale: CGFloat, extraTurns: Int = 0) -> (image: CGImage, pageSize: CGSize)? {
        let box = page.getBoxRect(.cropBox).standardized
        guard box.width > 0, box.height > 0, scale > 0 else { return nil }
        let quarterTurns = turns(of: page, extraTurns: extraTurns)
        let pageSize = quarterTurns.isMultiple(of: 2) ? box.size : CGSize(width: box.height, height: box.width)

        let width = max(1, Int((pageSize.width * scale).rounded()))
        let height = max(1, Int((pageSize.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: CGFloat(width) / pageSize.width, y: CGFloat(height) / pageSize.height)
        context.concatenate(orientation(turns: quarterTurns, box: box.size))
        context.translateBy(x: -box.minX, y: -box.minY)
        context.clip(to: box)
        context.drawPDFPage(page)

        return context.makeImage().map { ($0, pageSize) }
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
