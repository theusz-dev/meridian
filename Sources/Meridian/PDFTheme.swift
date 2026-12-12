import CoreImage
import SwiftUI

/// Tema de leitura dos PDFs. Vale para todos os documentos e muda só a exibição na tela: o arquivo e a
/// impressão continuam como são.
enum PDFTheme: String, CaseIterable, Identifiable, Sendable {
    case normal, sepia, night

    static let defaultsKey = "PDFReadingTheme"

    static var current: PDFTheme {
        PDFTheme(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .normal
    }

    static func choose(_ theme: PDFTheme) {
        UserDefaults.standard.set(theme.rawValue, forKey: defaultsKey)
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: "Normal"
        case .sepia: "Sépia"
        case .night: "Noturno"
        }
    }

    /// Cor da página no tema, para o espaço da miniatura enquanto ela não chega.
    var paper: Color {
        switch self {
        case .normal: .white
        case .sepia: Color(red: 0.957, green: 0.925, blue: 0.847)
        case .night: Color(red: 0.11, green: 0.11, blue: 0.118)
        }
    }

    /// Cada canal vira `bias + scale × valor`, no espaço linear em que o Core Image trabalha.
    private var matrix: (scale: SIMD3<Double>, bias: SIMD3<Double>)? {
        switch self {
        case .normal:
            nil
        case .sepia:
            // Papel creme (#F4ECD8) e texto marrom-escuro (#3B3026); as cores ganham um tom quente.
            (SIMD3(0.861, 0.810, 0.667), SIMD3(0.0437, 0.0296, 0.0194))
        case .night:
            // Página cinza-escura (#1C1C1E) e texto cinza-claro (#D9D9D9). A inversão troca também os
            // matizes; o giro de 180° no filtro seguinte os devolve.
            (SIMD3(-0.6823, -0.6823, -0.6823), SIMD3(0.6939, 0.6939, 0.6939))
        }
    }

    /// Filtros do Core Image que o `PDFView` aplica ao que desenha. Áreas transparentes continuam transparentes.
    func makeFilters() -> [CIFilter] {
        guard let matrix, let color = CIFilter(name: "CIColorMatrix") else { return [] }
        color.setValue(CIVector(x: matrix.scale.x, y: 0, z: 0, w: 0), forKey: "inputRVector")
        color.setValue(CIVector(x: 0, y: matrix.scale.y, z: 0, w: 0), forKey: "inputGVector")
        color.setValue(CIVector(x: 0, y: 0, z: matrix.scale.z, w: 0), forKey: "inputBVector")
        color.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
        color.setValue(CIVector(x: matrix.bias.x, y: matrix.bias.y, z: matrix.bias.z, w: 0), forKey: "inputBiasVector")
        guard self == .night, let hue = CIFilter(name: "CIHueAdjust") else { return [color] }
        hue.setValue(Double.pi, forKey: kCIInputAngleKey)
        return [color, hue]
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// A imagem com o tema aplicado, como o `PDFView` a mostra. Serve para as miniaturas das páginas.
    func apply(to image: CGImage) -> CGImage {
        var output = CIImage(cgImage: image)
        let extent = output.extent
        for filter in makeFilters() {
            filter.setValue(output, forKey: kCIInputImageKey)
            guard let result = filter.outputImage else { return image }
            output = result
        }
        guard self != .normal else { return image }
        return Self.context.createCGImage(output, from: extent) ?? image
    }
}

extension View {
    /// Aproximação do tema para imagens que aparecem por um instante, como a capa enquanto o PDF abre.
    @ViewBuilder
    func pdfTheme(_ theme: PDFTheme) -> some View {
        switch theme {
        case .normal: self
        case .sepia: colorMultiply(theme.paper)
        case .night: colorInvert().contrast(0.78).hueRotation(.degrees(180))
        }
    }
}
