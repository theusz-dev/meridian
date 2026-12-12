import AppKit
import PDFKit
import SwiftUI

/// Busca no texto do PDF atual: destaca todas as ocorrências e percorre uma de cada vez.
/// A barra continua aberta ao passar para outro PDF, que é buscado com o mesmo texto,
/// e fecha quando o arquivo atual não é PDF.
@MainActor
final class PDFSearch: ObservableObject {
    struct Status: Equatable {
        var count = 0
        /// Ocorrência selecionada, a partir de 0.
        var current: Int?
        var searching = false
    }

    @Published private(set) var isActive = false
    /// Há um PDF aberto e legível para buscar; PDFs ainda trancados por senha não contam.
    @Published private(set) var hasDocument = false
    @Published private(set) var status = Status()
    /// Muda a cada pedido de foco no campo (⌘F com a barra já aberta também seleciona o texto).
    @Published private(set) var focusRequest = 0
    /// Texto buscado. Cada mudança refaz a busca pouco depois de a digitação parar.
    @Published var query = "" {
        didSet { if query != oldValue { scheduleSearch() } }
    }

    private static let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    private static let highlight = NSColor(srgbRed: 1, green: 0.82, blue: 0.2, alpha: 0.5)
    private static let locale = Locale(identifier: "pt_BR")

    private weak var reader: PDFReader?
    private weak var searchedDocument: PDFDocument?
    private var matches: [PDFSelection] = []
    private var observers: [NSObjectProtocol] = []
    private var searchedText = ""
    /// Página em que a busca começou: o primeiro resultado mostrado é o primeiro a partir dela.
    private var startPage = 0
    private var searchTask: Task<Void, Never>?
    private var refreshScheduled = false

    var hasMatches: Bool { !matches.isEmpty }

    /// "4 de 27", "Buscando…" ou "Nada encontrado".
    var statusText: String {
        guard !Self.normalized(query).isEmpty else { return "" }
        if status.count == 0 { return status.searching ? "Buscando…" : "Nada encontrado" }
        let total = status.count.formatted(.number.locale(Self.locale)) + (status.searching ? "…" : "")
        return status.current.map { "\($0 + 1) de \(total)" } ?? total
    }

    // MARK: Barra

    func open() {
        isActive = true
        focusRequest += 1
        if matches.isEmpty || searchedText != Self.normalized(query) { search() }
    }

    func close(returnFocus: Bool = true) {
        guard isActive else { return }
        isActive = false
        reset()
        if returnFocus { reader?.focusDocument() }
    }

    /// Return no campo: busca já, se a digitação ainda não disparou a busca; senão, vai ao resultado seguinte.
    func submit(backward: Bool) {
        if searchTask != nil || searchedText != Self.normalized(query) {
            search()
        } else {
            step(backward ? -1 : 1)
        }
    }

    func next() { step(1) }
    func previous() { step(-1) }

    // MARK: Documento atual

    /// O leitor do PDF atual ficou pronto; com a barra aberta, busca nele o mesmo texto.
    func attach(_ reader: PDFReader) {
        self.reader = reader
        hasDocument = true
        if isActive { search() }
    }

    /// O documento do leitor foi recarregado: os resultados apontavam para o documento anterior.
    func refresh(_ reader: PDFReader) {
        guard self.reader === reader else { return }
        if isActive { search() } else { reset() }
    }

    func detach(_ reader: PDFReader) {
        guard self.reader === reader else { return }
        reset()
        self.reader = nil
        hasDocument = false
    }

    // MARK: Busca

    private func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            self?.search()
        }
    }

    private func search() {
        reset()
        let text = Self.normalized(query)
        searchedText = text
        guard isActive, let view = reader?.view, let document = view.document, !text.isEmpty else { return }
        startPage = view.currentPage.map { document.index(for: $0) } ?? 0
        status = Status(searching: true)
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .PDFDocumentDidFindMatch, object: document, queue: .main) { [weak self] note in
                let match = note.userInfo?["PDFDocumentFoundSelection"] as? PDFSelection
                MainActor.assumeIsolated {
                    if let match { self?.found(match, for: text) }
                }
            },
            center.addObserver(forName: .PDFDocumentDidEndFind, object: document, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finished() }
            },
        ]
        searchedDocument = document
        // O PDFKit percorre as páginas em segundo plano e avisa cada ocorrência, na ordem do documento.
        document.beginFindString(text, withOptions: Self.options)
    }

    /// Para a busca em andamento e apaga os resultados e os destaques.
    private func reset() {
        searchTask?.cancel()
        searchTask = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let document = searchedDocument, document.isFinding { document.cancelFindString() }
        searchedDocument = nil
        searchedText = ""
        matches = []
        reader?.view?.highlightedSelections = nil
        if status != Status() { status = Status() }
    }

    private func found(_ match: PDFSelection, for text: String) {
        // Descarta resultados atrasados de uma busca anterior no mesmo documento.
        guard text == searchedText,
              Self.normalized(match.string ?? "").compare(text, options: Self.options) == .orderedSame else { return }
        match.color = Self.highlight
        matches.append(match)
        if status.current == nil, let page = match.pages.first, let document = searchedDocument,
           document.index(for: page) >= startPage {
            select(matches.count - 1)
        }
        scheduleRefresh()
    }

    private func finished() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        searchedDocument = nil
        // Nenhum resultado depois da página inicial: volta ao começo do documento.
        if status.current == nil, !matches.isEmpty { select(0) }
        refresh()
        status.searching = false
        let message = matches.isEmpty ? "Nada encontrado"
            : matches.count == 1 ? "1 resultado" : "\(matches.count.formatted(.number.locale(Self.locale))) resultados"
        AccessibilityNotification.Announcement(message).post()
    }

    /// Junta vários resultados num só redesenho dos destaques e do contador.
    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshScheduled = false
                self?.refresh()
            }
        }
    }

    private func refresh() {
        reader?.view?.highlightedSelections = matches.isEmpty ? nil : matches
        if status.count != matches.count { status.count = matches.count }
    }

    private func step(_ delta: Int) {
        guard !matches.isEmpty else {
            NSSound.beep()
            return
        }
        let index = status.current.map { ($0 + delta + matches.count) % matches.count } ?? (delta > 0 ? 0 : matches.count - 1)
        select(index)
    }

    private func select(_ index: Int) {
        guard matches.indices.contains(index) else { return }
        status.current = index
        if status.count < matches.count { status.count = matches.count }
        reader?.reveal(matches[index])
    }

    /// Texto numa linha só, sem espaços repetidos.
    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }
}

/// Barra de busca em vidro, abaixo do nome do arquivo: campo, contador, anterior, seguinte e fechar.
/// Fica à vista enquanto a busca está aberta, mesmo quando os outros controles somem.
struct PDFSearchBar: View {
    @ObservedObject var search: PDFSearch

    var body: some View {
        if search.isActive && search.hasDocument {
            HStack(spacing: 2) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.leading, 9)
                    .padding(.trailing, 4)
                    .accessibilityHidden(true)
                SearchField(search: search)
                    .frame(width: 160, height: 22)
                Text(search.statusText)
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 56)
                    .padding(.horizontal, 4)
                    .accessibilityLabel(search.statusText)
                PDFRoundButton(symbol: "chevron.up", label: "Resultado anterior (⇧⌘G)", action: search.previous)
                    .disabled(!search.hasMatches)
                PDFRoundButton(symbol: "chevron.down", label: "Próximo resultado (⌘G)", action: search.next)
                    .disabled(!search.hasMatches)
                PDFRoundButton(symbol: "xmark", label: "Fechar busca (Esc)") { search.close() }
            }
            .padding(3)
            .pdfGlass(in: Capsule())
            .fixedSize()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Buscar no PDF")
        }
    }
}

/// Campo do AppKit: Return vai ao resultado seguinte, ⇧Return ao anterior e Esc fecha a busca.
private struct SearchField: NSViewRepresentable {
    @ObservedObject var search: PDFSearch

    func makeCoordinator() -> Coordinator { Coordinator(search: search) }

    func makeNSView(context: Context) -> FocusField {
        let field = FocusField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.font = .systemFont(ofSize: 12.5)
        field.textColor = .white
        field.placeholderString = "Buscar no PDF"
        field.stringValue = search.query
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Buscar no PDF")
        return field
    }

    func updateNSView(_ field: FocusField, context: Context) {
        context.coordinator.search = search
        if field.currentEditor() == nil, field.stringValue != search.query { field.stringValue = search.query }
        field.requestFocus(search.focusRequest)
    }

    /// Recebe o foco a cada novo pedido, assim que estiver numa janela.
    final class FocusField: NSTextField {
        private var handledRequest = 0
        private var pendingRequest = 0

        func requestFocus(_ request: Int) {
            guard request != handledRequest else { return }
            pendingRequest = request
            focusIfPending()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            focusIfPending()
        }

        private func focusIfPending() {
            guard pendingRequest != handledRequest, let window else { return }
            handledRequest = pendingRequest
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                window.makeFirstResponder(self)
                self.currentEditor()?.selectAll(nil)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var search: PDFSearch

        init(search: PDFSearch) { self.search = search }

        func controlTextDidChange(_ notification: Notification) {
            search.query = (notification.object as? NSTextField)?.stringValue ?? ""
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)),
                 #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                search.submit(backward: NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
            case #selector(NSResponder.cancelOperation(_:)):
                search.close()
            default:
                return false
            }
            return true
        }
    }
}
