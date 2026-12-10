import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Categoria de arquivo que o Meridian sabe abrir. Imagens animadas, RAW e PSD são `.image`.
enum MediaKind: String, CaseIterable, Hashable, Sendable {
    case image, video, pdf

    /// Rótulo do filtro por tipo na lista da pasta.
    var filterTitle: String {
        switch self {
        case .image: "Fotos"
        case .video: "Vídeos"
        case .pdf: "PDFs"
        }
    }

    /// Nome usado em textos como "Nenhum vídeo" e no menu de visualizador padrão.
    var categoryTitle: String {
        switch self {
        case .image: "Imagens"
        case .video: "Vídeos"
        case .pdf: "PDF"
        }
    }

    /// Símbolo do SF Symbols que identifica o tipo nas miniaturas.
    var symbol: String {
        switch self {
        case .image: "photo"
        case .video: "play.fill"
        case .pdf: "doc.richtext"
        }
    }

    /// O que a interface pode oferecer para este tipo. Cada tipo define as suas em seu próprio arquivo.
    var capabilities: MediaCapabilities {
        switch self {
        case .image: .image
        case .video: VideoMedia.capabilities
        case .pdf: PDFMedia.capabilities
        }
    }

    /// Tipos de conteúdo aceitos no painel Abrir.
    var contentTypes: [UTType] {
        switch self {
        case .image: [.image]
        case .video: [.movie]
        case .pdf: [.pdf]
        }
    }
}

/// Recursos da interface que dependem do tipo do arquivo.
struct MediaCapabilities: Sendable {
    /// Zoom pelos botões, atalhos e gestos. O visualizador do tipo responde a `ViewerModel.camera`.
    var zoom: Bool
    var rotate: Bool
    var crop: Bool
    /// "Salvar cópia…" gera uma imagem a partir do que está na tela (imagem, quadro ou página).
    var saveCopy: Bool
    /// "Ajustar janela à foto", usando `ImagePreview.pixels` como proporção.
    var fitWindow: Bool

    static let image = MediaCapabilities(zoom: true, rotate: true, crop: true, saveCopy: true, fitWindow: true)
}

enum MediaTypes {
    private static let imageTypes = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        .compactMap { UTType($0) }.filter { $0.conforms(to: .image) }
    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "png", "apng", "gif", "tif", "tiff", "heic", "heif", "heics", "webp", "avif",
        "bmp", "ico", "icns", "jp2", "jxl", "dng", "psd"
    ]
    /// Formatos que o AVFoundation abre. WebM e Matroska ficam de fora por não serem reproduzidos nativamente.
    private static let videoTypes = AVURLAsset.audiovisualTypes().compactMap { UTType($0.rawValue) }
        .filter { $0.conforms(to: .movie) }
    private static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "3gp", "3g2"]

    static func kind(of url: URL) -> MediaKind? {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        if ext == "pdf" { return .pdf }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if imageTypes.contains(where: { type.conforms(to: $0) }) { return .image }
        if videoTypes.contains(where: { type.conforms(to: $0) }) { return .video }
        return nil
    }
}
