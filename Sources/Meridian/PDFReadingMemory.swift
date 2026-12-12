import Foundation

/// Como a página se encaixa na área visível. Onde aparece como opcional, `nil` quer dizer zoom livre.
enum PDFFit: String, Codable, Sendable {
    /// A página inteira cabe na área visível.
    case page
    /// A largura da página ocupa a largura da área visível.
    case width
}

/// Como as páginas se sucedem na tela.
enum PDFLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Uma página embaixo da outra, numa rolagem só.
    case continuous
    /// Uma página de cada vez; Page Down e › trocam de página.
    case single
    /// Duas páginas lado a lado, numa rolagem só.
    case twoUp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .continuous: "Rolagem contínua"
        case .single: "Página por vez"
        case .twoUp: "Duas páginas"
        }
    }
}

/// Giro das páginas na tela, em quartos de volta no sentido horário: um para o documento todo e, somado a ele,
/// um para cada página girada sozinha. O arquivo não muda.
struct PDFTurns: Equatable, Sendable {
    var document = 0
    /// Páginas, a partir de 0, giradas além do documento.
    var pages: [Int: Int] = [:]

    var isEmpty: Bool { document == 0 && pages.isEmpty }

    /// Quartos de volta da página, de 0 a 3.
    func turns(of index: Int) -> Int {
        Self.normalized(document + (pages[index] ?? 0))
    }

    mutating func rotate(page index: Int, by delta: Int) {
        let turns = Self.normalized((pages[index] ?? 0) + delta)
        pages[index] = turns == 0 ? nil : turns
    }

    mutating func rotateAll(by delta: Int) {
        document = Self.normalized(document + delta)
    }

    /// Esquece as páginas que o documento não tem mais.
    mutating func limit(to pageCount: Int) {
        pages = pages.filter { $0.key < pageCount }
    }

    private static func normalized(_ turns: Int) -> Int { (turns % 4 + 4) % 4 }
}

/// Lembra onde a leitura de cada PDF parou: o ponto da página no canto superior esquerdo e o ajuste ou zoom.
/// Fica nas preferências do app, limitado aos documentos lidos mais recentemente.
@MainActor
enum PDFReadingMemory {
    struct Position: Codable {
        /// Índice da página, a partir de 0.
        var page: Int
        /// Ponto da página, em pontos da página, que fica no canto superior esquerdo da área visível.
        var x: Double
        var y: Double
        /// Ajuste em uso; `nil` quando o zoom foi escolhido livremente e vale `scale`.
        var fit: PDFFit?
        var scale: Double
        var date: Date
        /// Modo de exibição, quando não é a rolagem contínua.
        var layout: PDFLayout?
        /// Em duas páginas, a capa fica sozinha e as páginas seguintes formam pares como num livro aberto.
        var cover: Bool?
        /// Giro de todas as páginas na tela, em quartos de volta no sentido horário.
        var turns: Int?
        /// Giro de cada página girada sozinha, pelo índice dela escrito por extenso.
        var pageTurns: [String: Int]?

        var rotation: PDFTurns {
            var rotation = PDFTurns(document: turns ?? 0)
            for (key, value) in pageTurns ?? [:] {
                if let index = Int(key), index >= 0 { rotation.rotate(page: index, by: value) }
            }
            return rotation
        }

        mutating func setRotation(_ rotation: PDFTurns) {
            turns = rotation.document == 0 ? nil : rotation.document
            pageTurns = rotation.pages.isEmpty ? nil
                : Dictionary(uniqueKeysWithValues: rotation.pages.map { (String($0.key), $0.value) })
        }
    }

    private static let key = "PDFReadingPositions"
    private static let limit = 300
    private static var cache: [String: Position]?

    static func position(for url: URL) -> Position? {
        positions[url.standardizedFileURL.path]
    }

    /// Guarda a posição do documento; `nil` esquece a posição.
    static func save(_ position: Position?, for url: URL) {
        var all = positions
        let path = url.standardizedFileURL.path
        if let position {
            all[path] = position
        } else if all.removeValue(forKey: path) == nil {
            return
        }
        if all.count > limit {
            for (oldPath, _) in all.sorted(by: { $0.value.date < $1.value.date }).prefix(all.count - limit) {
                all.removeValue(forKey: oldPath)
            }
        }
        cache = all
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: key)
    }

    private static var positions: [String: Position] {
        if let cache { return cache }
        let stored = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([String: Position].self, from: $0) } ?? [:]
        cache = stored
        return stored
    }
}
