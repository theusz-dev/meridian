import PDFKit
import SwiftUI

/// Conteúdo do PDF aberto que a barra lateral mostra: as páginas e o sumário.
/// Cada abertura do documento ganha um `id` novo, que também separa as miniaturas em cache.
struct PDFContents: Equatable {
    let id = UUID()
    let document: PDFDocument
    let url: URL
    /// Itens do sumário em ordem de leitura, já achatados, com a profundidade de cada um.
    let outline: [PDFOutlineItem]
    private let destinations: [PDFDestination?]

    private static let maxItems = 5000
    private static let maxDepth = 12

    @MainActor
    init(document: PDFDocument, url: URL) {
        self.document = document
        self.url = url
        var items: [PDFOutlineItem] = []
        var destinations: [PDFDestination?] = []
        func visit(_ node: PDFOutline, depth: Int, parent: Int?) {
            for position in 0..<node.numberOfChildren {
                guard items.count < Self.maxItems, let child = node.child(at: position) else { return }
                let id = items.count
                let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                let page = destination?.page
                let index = page.map { document.index(for: $0) }.flatMap { $0 == NSNotFound ? nil : $0 }
                let descends = child.numberOfChildren > 0 && depth < Self.maxDepth
                let title = (child.label ?? "").split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
                items.append(PDFOutlineItem(id: id, title: title.isEmpty ? "Sem título" : title, depth: depth,
                                            parent: parent, hasChildren: descends, opensInitially: child.isOpen,
                                            pageIndex: index, pageLabel: page?.label ?? index.map { "\($0 + 1)" }))
                destinations.append(index == nil ? nil : destination)
                if descends { visit(child, depth: depth + 1, parent: id) }
            }
        }
        if let root = document.outlineRoot { visit(root, depth: 0, parent: nil) }
        outline = items
        self.destinations = destinations
    }

    func destination(of item: PDFOutlineItem) -> PDFDestination? {
        destinations.indices.contains(item.id) ? destinations[item.id] : nil
    }

    /// Seção em que a página está: o último item do sumário que começa nela ou antes dela.
    func section(containing pageIndex: Int) -> Int? {
        var best: Int?
        var bestPage = -1
        for item in outline {
            guard let start = item.pageIndex, start <= pageIndex, start >= bestPage else { continue }
            best = item.id
            bestPage = start
        }
        return best
    }

    static func == (lhs: PDFContents, rhs: PDFContents) -> Bool { lhs.id == rhs.id }
}

struct PDFOutlineItem: Identifiable, Equatable {
    let id: Int
    let title: String
    let depth: Int
    let parent: Int?
    let hasChildren: Bool
    /// O próprio PDF pede que o item comece aberto.
    let opensInitially: Bool
    /// Página de destino, a partir de 0; `nil` quando o item não leva a nenhuma página do documento.
    let pageIndex: Int?
    let pageLabel: String?
}

/// Miniaturas das páginas, desenhadas uma de cada vez fora da thread principal, com uma cópia própria do
/// documento para não disputar o PDF que está na tela.
actor PDFPageThumbnails {
    static let shared = PDFPageThumbnails()
    static let maxPixel = 280

    private final class Cache: @unchecked Sendable {
        let images: NSCache<NSString, CGImage> = {
            let cache = NSCache<NSString, CGImage>()
            // Cerca de 300 miniaturas de página A4; o sistema ainda esvazia o cache se faltar memória.
            cache.totalCostLimit = 64 << 20
            return cache
        }()
    }

    private nonisolated let cache = Cache()
    private var source: (id: UUID, document: CGPDFDocument)?

    private nonisolated static func key(_ index: Int, of document: UUID, theme: PDFTheme, turns: Int) -> NSString {
        "\(document.uuidString)#\(index)#\(theme.rawValue)#\(turns)" as NSString
    }

    /// Miniatura já desenhada, sem esperar; serve para não piscar ao rolar de volta.
    nonisolated func cached(_ index: Int, of document: UUID, theme: PDFTheme = .normal, turns: Int = 0) -> CGImage? {
        cache.images.object(forKey: Self.key(index, of: document, theme: theme, turns: turns))
    }

    /// Miniatura da página, com o tema de leitura e o giro na tela aplicados como no documento.
    func image(_ index: Int, of document: UUID, url: URL, password: String?, theme: PDFTheme = .normal,
               turns: Int = 0) -> CGImage? {
        let key = Self.key(index, of: document, theme: theme, turns: turns)
        if let image = cache.images.object(forKey: key) { return image }
        // A célula pode ter saído da tela enquanto esperava a vez.
        guard !Task.isCancelled, let pdf = open(document, url: url, password: password),
              let page = pdf.page(at: index + 1),
              let drawn = PDFCover.draw(page, maxPixel: Self.maxPixel, extraTurns: turns)?.image else { return nil }
        let image = theme.apply(to: drawn)
        cache.images.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    private func open(_ id: UUID, url: URL, password: String?) -> CGPDFDocument? {
        if let source, source.id == id { return source.document }
        guard let document = CGPDFDocument(url as CFURL) else { return nil }
        if document.isEncrypted && !document.isUnlocked {
            if !document.unlockWithPassword(""), let password { _ = document.unlockWithPassword(password) }
            guard document.isUnlocked else { return nil }
        }
        source = (id, document)
        return document
    }
}

// MARK: - Páginas

/// Grade de miniaturas das páginas. A página atual fica marcada e sempre à vista; um clique vai até ela.
struct PDFPageList: View {
    @ObservedObject var navigation: PDFNavigation
    let contents: PDFContents
    @AppStorage(PDFTheme.defaultsKey) private var theme = PDFTheme.normal

    var body: some View {
        let current = navigation.state.page - 1
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8, alignment: .top)], spacing: 12) {
                    ForEach(0..<contents.document.pageCount, id: \.self) { index in
                        PageThumbnail(contents: contents, index: index, current: index == current, theme: theme,
                                      turns: navigation.state.turns.turns(of: index)) {
                            navigation.goToPage(index: index)
                        }
                        .id(index)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
            .onChange(of: current) { _, page in
                proxy.scrollTo(page)
            }
            .task {
                // Ao abrir a aba, a página atual aparece no meio da lista.
                proxy.scrollTo(current, anchor: .center)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Páginas")
    }
}

private struct PageThumbnail: View {
    let contents: PDFContents
    let index: Int
    let current: Bool
    let theme: PDFTheme
    /// Giro da página na tela, em quartos de volta.
    let turns: Int
    let action: () -> Void
    /// Miniatura e a aparência (tema e giro) com que foi desenhada.
    @State private var image: (CGImage, String)?
    @State private var hovered = false

    var body: some View {
        let page = contents.document.page(at: index)
        let size = page.map(PDFDetails.size(of:)) ?? CGSize(width: 595, height: 842)
        let label = page?.label ?? "\(index + 1)"
        let look = "\(theme.rawValue)#\(turns)"
        let shown = image.flatMap { $0.1 == look ? $0.0 : nil }
            ?? PDFPageThumbnails.shared.cached(index, of: contents.id, theme: theme, turns: turns)
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    theme.paper
                    if let shown {
                        Image(decorative: shown, scale: 1)
                            .resizable()
                            .interpolation(.high)
                    }
                }
                .aspectRatio(max(size.width, 1) / max(size.height, 1), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .padding(3)
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(current ? MeridianTheme.accent : Color.white.opacity(hovered ? 0.3 : 0),
                                      lineWidth: current ? 2.5 : 1.5)
                }
                .frame(height: 136)
                Text(label)
                    .font(.system(size: 10.5, weight: current ? .semibold : .regular, design: .monospaced))
                    .lineLimit(1)
                    .foregroundStyle(current ? MeridianTheme.backdrop : Color.white.opacity(0.66))
                    .padding(.horizontal, 6)
                    .frame(minHeight: 17)
                    .background(current ? MeridianTheme.accent : Color.clear, in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Página \(label)")
        .accessibilityLabel("Página \(label)")
        .accessibilityAddTraits(current ? .isSelected : [])
        .task(id: "\(index)#\(look)") {
            guard shown == nil else { return }
            // Células que passam voando numa rolagem rápida não chegam a pedir o desenho.
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            let rendered = await PDFPageThumbnails.shared.image(index, of: contents.id, url: contents.url,
                                                                password: PDFPasswords.password(for: contents.url),
                                                                theme: theme, turns: turns)
            if !Task.isCancelled, let rendered { image = (rendered, look) }
        }
    }
}

// MARK: - Sumário

/// Sumário do PDF com a seção atual marcada. Com ⌥, a seta abre ou fecha também os níveis de dentro.
struct PDFOutlineList: View {
    @ObservedObject var navigation: PDFNavigation
    let contents: PDFContents
    @State private var expanded: Set<Int>

    init(navigation: PDFNavigation, contents: PDFContents) {
        self.navigation = navigation
        self.contents = contents
        let opened = contents.outline.filter { $0.hasChildren && $0.opensInitially }.map(\.id)
        // Com até três itens no primeiro nível, eles já começam abertos; fora isso, vale o que o PDF pede.
        let topLevel = contents.outline.filter { $0.depth == 0 }
        let small = topLevel.count <= 3 ? topLevel.filter(\.hasChildren).map(\.id) : []
        _expanded = State(initialValue: Set(opened + small))
    }

    var body: some View {
        let rows = visibleRows
        let highlighted = highlightedRow(among: rows)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(rows) { item in
                        OutlineRow(item: item, expanded: expanded.contains(item.id), current: item.id == highlighted,
                                   toggle: { toggle(item) }, open: { navigation.go(to: item) })
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .onChange(of: highlighted) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .task {
                if let highlighted { proxy.scrollTo(highlighted, anchor: .center) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sumário")
    }

    /// Itens à vista: os que não estão dentro de um item fechado.
    private var visibleRows: [PDFOutlineItem] {
        var rows: [PDFOutlineItem] = []
        var closedDepth: Int?
        for item in contents.outline {
            if let depth = closedDepth {
                if item.depth > depth { continue }
                closedDepth = nil
            }
            rows.append(item)
            if item.hasChildren && !expanded.contains(item.id) { closedDepth = item.depth }
        }
        return rows
    }

    /// A seção atual ou, se ela estiver dentro de um item fechado, o item fechado que a contém.
    private func highlightedRow(among rows: [PDFOutlineItem]) -> Int? {
        guard navigation.state.page > 0, var id = contents.section(containing: navigation.state.page - 1) else { return nil }
        let visible = Set(rows.map(\.id))
        while !visible.contains(id) {
            guard let parent = contents.outline[id].parent else { return nil }
            id = parent
        }
        return id
    }

    private func toggle(_ item: PDFOutlineItem) {
        let opening = !expanded.contains(item.id)
        var ids = [item.id]
        if NSEvent.modifierFlags.contains(.option) {
            ids += contents.outline.dropFirst(item.id + 1).prefix { $0.depth > item.depth }.filter(\.hasChildren).map(\.id)
        }
        if opening { expanded.formUnion(ids) } else { expanded.subtract(ids) }
    }
}

private struct OutlineRow: View {
    let item: PDFOutlineItem
    let expanded: Bool
    let current: Bool
    let toggle: () -> Void
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 2) {
            if item.hasChildren {
                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 18, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .help(expanded ? "Recolher (⌥ recolhe os níveis de dentro)" : "Expandir (⌥ expande os níveis de dentro)")
                .accessibilityLabel(expanded ? "Recolher \(item.title)" : "Expandir \(item.title)")
            } else {
                Color.clear.frame(width: 18, height: 1)
            }
            Button(action: open) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: item.depth == 0 || current ? .medium : .regular))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.white.opacity(item.pageIndex == nil ? 0.4 : current ? 1 : 0.82))
                    Spacer(minLength: 0)
                    if let label = item.pageLabel {
                        Text(label)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .fixedSize()
                    }
                }
                .padding(.vertical, 5)
                .padding(.trailing, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(item.pageIndex == nil)
            .help(item.title)
            .accessibilityLabel(item.pageLabel.map { "\(item.title), página \($0)" } ?? item.title)
            .accessibilityAddTraits(current ? .isSelected : [])
        }
        .padding(.leading, CGFloat(item.depth) * 14)
        .background(Color.white.opacity(current ? 0.16 : hovered ? 0.07 : 0),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { hovered = $0 }
    }
}
