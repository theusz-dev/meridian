import PDFKit
import SwiftUI

/// Metadados do PDF aberto, exibidos no painel de informações.
struct PDFDetails: Equatable {
    var title: String?
    var author: String?
    /// Programa que criou o documento (ou, na falta dele, o que gerou o PDF).
    var application: String?
    var created: Date?
    var modified: Date?
    /// Versão do formato, como "1.7".
    var version: String
    var needsPassword: Bool
    var allowsPrinting: Bool
    var allowsCopying: Bool

    @MainActor
    init(document: PDFDocument, needsPassword: Bool) {
        let attributes = document.documentAttributes ?? [:]
        /// Texto do metadado numa linha só: alguns geradores gravam quebras de linha e espaços repetidos.
        func text(_ key: PDFDocumentAttribute) -> String? {
            let words = (attributes[key] as? String)?.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) ?? []
            return words.isEmpty ? nil : words.joined(separator: " ")
        }
        title = text(.titleAttribute)
        author = text(.authorAttribute)
        application = text(.creatorAttribute) ?? text(.producerAttribute)
        created = attributes[PDFDocumentAttribute.creationDateAttribute] as? Date
        modified = attributes[PDFDocumentAttribute.modificationDateAttribute] as? Date
        version = "\(document.majorVersion).\(document.minorVersion)"
        self.needsPassword = needsPassword
        allowsPrinting = document.allowsPrinting
        allowsCopying = document.allowsCopying
    }

    /// "Senha para abrir · Impressão bloqueada", ou `nil` quando nada está protegido.
    var protection: String? {
        var parts: [String] = []
        if needsPassword { parts.append("Senha para abrir") }
        if !allowsPrinting { parts.append("Impressão bloqueada") }
        if !allowsCopying { parts.append("Cópia bloqueada") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Tamanho da página em pontos, já girada como aparece na tela.
    static func size(of page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox).size
        return (page.rotation / 90).isMultiple(of: 2) ? box : CGSize(width: box.height, height: box.width)
    }

    private static let papers: [(name: String, millimeters: CGSize)] = [
        ("A3", CGSize(width: 297, height: 420)),
        ("A4", CGSize(width: 210, height: 297)),
        ("A5", CGSize(width: 148, height: 210)),
        ("Carta", CGSize(width: 215.9, height: 279.4)),
        ("Legal", CGSize(width: 215.9, height: 355.6)),
    ]

    /// "A4 (210 × 297 mm)" ou, para papéis sem nome, só as medidas.
    static func paperDescription(_ points: CGSize) -> String {
        let width = points.width * 25.4 / 72
        let height = points.height * 25.4 / 72
        let measures = "\(Int(width.rounded())) × \(Int(height.rounded())) mm"
        let paper = papers.first { paper in
            let size = paper.millimeters
            return (abs(size.width - width) < 2 && abs(size.height - height) < 2)
                || (abs(size.width - height) < 2 && abs(size.height - width) < 2)
        }
        return paper.map { "\($0.name) (\(measures))" } ?? measures
    }
}

/// Linhas do painel de informações para PDFs. Enquanto o documento carrega, usa a capa.
struct PDFInfoRows: View {
    @ObservedObject var navigation: PDFNavigation
    let preview: ImagePreview

    private static let locale = Locale(identifier: "pt_BR")

    var body: some View {
        let details = navigation.details
        let state = navigation.state
        if let title = details?.title { row("Título", title) }
        if let author = details?.author { row("Autor", author) }
        if state.pageCount > 0 {
            row("Páginas", state.pageCount.formatted(.number.locale(Self.locale)))
        } else if let caption = preview.caption {
            row("Páginas", caption)
        }
        let pageSize = state.pageSize == .zero ? preview.pixels : state.pageSize
        if details != nil || preview.caption != nil {
            row(state.pageCount > 1 ? "Página atual" : "Página", PDFDetails.paperDescription(pageSize))
        }
        row("Formato", details.map { "PDF \($0.version)" } ?? preview.format)
        if let application = details?.application { row("Criado com", application) }
        if let created = details?.created { row("Criado em", Self.format(created)) }
        if let modified = details?.modified { row("Modificado em", Self.format(modified)) }
        if let protection = details?.protection { row("Proteção", protection) }
    }

    /// Valores longos, como títulos e nomes de programas, quebram em até três linhas sem apertar o rótulo.
    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent {
            Text(value)
                .lineLimit(3)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } label: {
            Text(label).fixedSize()
        }
    }

    private static func format(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
    }
}
