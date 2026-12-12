import AppKit
import PDFKit

/// Cores das marcações, as mesmas do destaque, do sublinhado, do tachado e das notas.
enum PDFMarkupColor: String, CaseIterable, Identifiable, Sendable {
    case yellow, green, blue, pink, purple

    static let defaultsKey = "PDFMarkupColor"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .yellow: "Amarelo"
        case .green: "Verde"
        case .blue: "Azul"
        case .pink: "Rosa"
        case .purple: "Roxo"
        }
    }

    var color: NSColor {
        switch self {
        case .yellow: NSColor(srgbRed: 1, green: 0.84, blue: 0.2, alpha: 1)
        case .green: NSColor(srgbRed: 0.42, green: 0.84, blue: 0.36, alpha: 1)
        case .blue: NSColor(srgbRed: 0.36, green: 0.66, blue: 1, alpha: 1)
        case .pink: NSColor(srgbRed: 1, green: 0.45, blue: 0.64, alpha: 1)
        case .purple: NSColor(srgbRed: 0.7, green: 0.5, blue: 1, alpha: 1)
        }
    }

    /// Cor escolhida por último, usada nas marcações seguintes.
    static var current: PDFMarkupColor {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(PDFMarkupColor.init(rawValue:)) ?? .yellow
    }

    static func choose(_ color: PDFMarkupColor) {
        UserDefaults.standard.set(color.rawValue, forKey: defaultsKey)
    }
}

/// Marcações sobre o texto selecionado.
enum PDFMarkupKind: String, CaseIterable, Identifiable, Sendable {
    case highlight, underline, strikeOut

    static let defaultsKey = "PDFMarkerKind"

    var id: String { rawValue }

    /// Estilo usado pelo marcador.
    static var current: PDFMarkupKind {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(PDFMarkupKind.init(rawValue:)) ?? .highlight
    }

    var subtype: PDFAnnotationSubtype {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strikeOut: .strikeOut
        }
    }

    /// Verbo do comando, como no menu.
    var command: String {
        switch self {
        case .highlight: "Destacar"
        case .underline: "Sublinhar"
        case .strikeOut: "Riscar"
        }
    }

    /// Nome da marcação, como em Desfazer destaque.
    var noun: String {
        switch self {
        case .highlight: "destaque"
        case .underline: "sublinhado"
        case .strikeOut: "tachado"
        }
    }

    var symbol: String {
        switch self {
        case .highlight: "highlighter"
        case .underline: "underline"
        case .strikeOut: "strikethrough"
        }
    }

    /// Atalho, o mesmo do Pré-Visualização, com ⌃⌘.
    var key: String {
        switch self {
        case .highlight: "h"
        case .underline: "u"
        case .strikeOut: "s"
        }
    }

    /// Retângulo de cada linha da marcação, nas coordenadas da página.
    static func lines(of annotation: PDFAnnotation) -> [CGRect] {
        let points = (annotation.quadrilateralPoints ?? []).map(\.pointValue)
        let origin = annotation.bounds.origin
        let rects = stride(from: 0, to: points.count - points.count % 4, by: 4).map { start -> CGRect in
            let quad = points[start..<start + 4]
            let xs = quad.map(\.x), ys = quad.map(\.y)
            return CGRect(x: xs.min()! + origin.x, y: ys.min()! + origin.y,
                          width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }
        return rects.isEmpty ? [annotation.bounds] : rects
    }

    init?(annotation: PDFAnnotation) {
        switch annotation.type {
        case "Highlight": self = .highlight
        case "Underline": self = .underline
        case "StrikeOut": self = .strikeOut
        default: return nil
        }
    }

    /// O destaque fica translúcido para o texto continuar legível.
    func paint(_ color: PDFMarkupColor) -> NSColor {
        self == .highlight ? color.color.withAlphaComponent(0.45) : color.color
    }

    /// Uma anotação por página, com um retângulo por linha, a partir da seleção.
    func annotations(for selection: PDFSelection, color: PDFMarkupColor) -> [(page: PDFPage, annotation: PDFAnnotation)] {
        var lines: [ObjectIdentifier: (page: PDFPage, rects: [CGRect])] = [:]
        var order: [ObjectIdentifier] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let rect = line.bounds(for: page)
                guard rect.width > 0.5, rect.height > 0.5 else { continue }
                let key = ObjectIdentifier(page)
                if lines[key] == nil {
                    lines[key] = (page, [])
                    order.append(key)
                }
                lines[key]?.rects.append(rect)
            }
        }
        return order.compactMap { key in
            guard let entry = lines[key], let first = entry.rects.first else { return nil }
            let bounds = entry.rects.dropFirst().reduce(first) { $0.union($1) }
            let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
            // Os pontos de cada linha contam a partir do canto da anotação.
            annotation.quadrilateralPoints = entry.rects.flatMap { rect in
                [CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY),
                 CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY)]
                    .map { NSValue(point: CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY)) }
            }
            annotation.color = paint(color)
            annotation.modificationDate = Date()
            return (entry.page, annotation)
        }
    }
}

enum PDFNote {
    static let size: CGFloat = 22

    /// Nota com o canto superior esquerdo no ponto, dentro da página.
    static func make(at point: CGPoint, on page: PDFPage, color: PDFMarkupColor) -> PDFAnnotation {
        let box = page.bounds(for: .cropBox)
        let x = min(max(point.x, box.minX), box.maxX - size)
        let y = min(max(point.y - size, box.minY), box.maxY - size)
        let note = PDFAnnotation(bounds: CGRect(x: x, y: y, width: size, height: size), forType: .text, withProperties: nil)
        note.iconType = .comment
        note.color = color.color
        note.contents = ""
        note.modificationDate = Date()
        return note
    }

    static func isNote(_ annotation: PDFAnnotation) -> Bool { annotation.type == "Text" }
}

/// Documento editado e o arquivo de onde ele veio.
struct PDFEditContext {
    let document: PDFDocument
    let url: URL
    /// O documento só abriu com senha; a cópia salva continua pedindo a mesma.
    let needsPassword: Bool
}

/// PDFs com alterações ainda não salvas numa cópia. Ficam na memória enquanto o app estiver aberto, para a
/// pessoa poder passar a outros arquivos e voltar sem perder nada; o arquivo original nunca é regravado.
@MainActor
enum PDFEdits {
    private struct Entry {
        let context: PDFEditContext
        /// Marcações feitas menos as desfeitas.
        var changes = 0
        /// Algum campo de formulário está diferente do arquivo.
        var formEdited = false

        var isEdited: Bool { changes != 0 || formEdited }
    }

    /// Valores dos campos como estão no arquivo, para saber se o formulário foi preenchido.
    private final class FormBaseline {
        let values: [String: String]
        let context: PDFEditContext
        init(values: [String: String], context: PDFEditContext) {
            self.values = values
            self.context = context
        }
    }

    /// Avisa, com a URL em `object`, que um PDF ganhou alterações ou deixou de tê-las.
    static let didChange = Notification.Name("MeridianPDFEditsDidChange")
    /// Avisa, com a URL em `object`, que as alterações foram descartadas e o arquivo deve ser lido de novo.
    static let didDiscard = Notification.Name("MeridianPDFEditsDidDiscard")
    /// Avisa, com o documento em `object` e as páginas em `pages`, que anotações mudaram.
    static let didEditAnnotations = Notification.Name("MeridianPDFEditsDidEditAnnotations")

    private static var entries: [URL: Entry] = [:]
    private static let undoManagers = NSMapTable<PDFDocument, UndoManager>.weakToStrongObjects()
    private static let baselines = NSMapTable<PDFDocument, FormBaseline>.weakToStrongObjects()

    private static func key(_ url: URL) -> URL { url.standardizedFileURL }

    /// Documento com alterações não salvas, para abrir no lugar do arquivo.
    static func context(for url: URL) -> PDFEditContext? { entries[key(url)]?.context }

    static func isEdited(_ url: URL) -> Bool { entries[key(url)]?.isEdited == true }

    /// Só os campos de formulário mudaram; nenhuma marcação.
    static func onlyFormsEdited(_ url: URL) -> Bool {
        entries[key(url)].map { $0.changes == 0 && $0.formEdited } ?? false
    }

    /// PDFs com alterações não salvas.
    static var editedURLs: [URL] { entries.filter(\.value.isEdited).map(\.key).sorted { $0.path < $1.path } }

    /// Desfazer e Refazer de cada documento, que continuam valendo depois de passar a outro arquivo e voltar.
    static func undoManager(for document: PDFDocument) -> UndoManager {
        if let manager = undoManagers.object(forKey: document) { return manager }
        // Agrupa por evento, como o da janela: campos de texto da janela (formulários, busca) também registram nele.
        let manager = UndoManager()
        undoManagers.setObject(manager, forKey: document)
        return manager
    }

    /// Faz uma alteração e a registra para Desfazer, com o nome que aparece no menu (Desfazer Destaque).
    static func perform(_ name: String, in context: PDFEditContext, pages: [PDFPage],
                        _ forward: @escaping () -> Void, undo backward: @escaping () -> Void) {
        apply(name, in: context, pages: pages, delta: 1, forward, undo: backward)
    }

    private static func apply(_ name: String, in context: PDFEditContext, pages: [PDFPage], delta: Int,
                              _ forward: @escaping () -> Void, undo backward: @escaping () -> Void) {
        forward()
        update(context) { $0.changes += delta }
        NotificationCenter.default.post(name: didEditAnnotations, object: context.document, userInfo: ["pages": pages])
        let manager = undoManager(for: context.document)
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: context.document) { _ in
            MainActor.assumeIsolated {
                apply(name, in: context, pages: pages, delta: -delta, backward, undo: forward)
            }
        }
        manager.setActionName(name)
        manager.endUndoGrouping()
    }

    private static func update(_ context: PDFEditContext, _ change: (inout Entry) -> Void) {
        let key = key(context.url)
        var entry = entries[key].flatMap { $0.context.document === context.document ? $0 : nil } ?? Entry(context: context)
        let wasEdited = entries[key]?.isEdited == true
        change(&entry)
        entries[key] = entry.isEdited ? entry : nil
        if entry.isEdited != wasEdited { NotificationCenter.default.post(name: didChange, object: key) }
    }

    // MARK: Formulários

    /// Guarda os valores dos campos como estão no arquivo, na primeira vez que o documento aparece.
    static func trackForms(in context: PDFEditContext) {
        guard baselines.object(forKey: context.document) == nil, PDFForms.hasForm(context.document) else { return }
        baselines.setObject(FormBaseline(values: PDFForms.values(of: context.document), context: context),
                            forKey: context.document)
    }

    /// Compara os campos com o arquivo e marca o documento como alterado, ou não.
    static func syncForms(of document: PDFDocument) {
        guard let baseline = baselines.object(forKey: document) else { return }
        let edited = PDFForms.values(of: document) != baseline.values
        let current = entries[key(baseline.context.url)]
        guard edited != (current?.context.document === document && current?.formEdited == true) else { return }
        update(baseline.context) { $0.formEdited = edited }
    }

    /// Antes de encerrar: confere os formulários de todos os documentos abertos.
    static func syncAllForms() {
        for document in baselines.keyEnumerator().allObjects.compactMap({ $0 as? PDFDocument }) {
            syncForms(of: document)
        }
    }

    // MARK: Salvar e descartar

    /// Quando o próprio Meridian gravou cada arquivo, para a releitura que vem em seguida não se anunciar.
    private static var ownSaves: [URL: Date] = [:]

    static func noteOwnSave(_ url: URL) { ownSaves[key(url)] = Date() }

    static func isOwnSave(_ url: URL) -> Bool {
        ownSaves[key(url)].map { Date().timeIntervalSince($0) < 3 } == true
    }

    /// Esquece as alterações. `reload` pede ao leitor aberto que volte à versão do disco.
    static func discard(_ url: URL, reload: Bool = true) {
        let key = key(url)
        guard let entry = entries.removeValue(forKey: key) else { return }
        undoManagers.object(forKey: entry.context.document)?.removeAllActions()
        baselines.removeObject(forKey: entry.context.document)
        NotificationCenter.default.post(name: didChange, object: key)
        if reload { NotificationCenter.default.post(name: didDiscard, object: key) }
    }

    /// Grava uma cópia do documento com as anotações e os campos preenchidos. `fileRotations` devolve a rotação
    /// que cada página girada só na tela tem no arquivo, para a cópia não levar o giro da tela.
    static func writeCopy(of document: PDFDocument, password: String?, fileRotations: [Int: Int],
                          to destination: URL) throws {
        let folder = destination.deletingLastPathComponent()
        let temporary = folder.appendingPathComponent(".meridian-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporary) }
        if fileRotations.isEmpty {
            guard document.write(to: temporary) else { throw CocoaError(.fileWriteUnknown) }
        } else {
            // O giro da tela está nas próprias páginas; uma segunda cópia na memória volta à rotação do arquivo
            // sem mexer no documento à vista.
            guard let data = document.dataRepresentation(), let copy = PDFDocument(data: data) else {
                throw CocoaError(.fileWriteUnknown)
            }
            if copy.isLocked, !(password.map(copy.unlock(withPassword:)) ?? false) { throw CocoaError(.fileWriteNoPermission) }
            for (index, rotation) in fileRotations { copy.page(at: index)?.rotation = rotation }
            guard copy.write(to: temporary) else { throw CocoaError(.fileWriteUnknown) }
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
    }
}

/// Campos de formulário (AcroForm) de um documento.
enum PDFForms {
    /// Documentos até este tamanho têm as páginas percorridas atrás de campos, quando o catálogo não declara um formulário.
    private static let scanLimit = 60

    /// O documento tem campos de formulário. O catálogo costuma declará-los; alguns geradores (o próprio PDFKit)
    /// só põem os campos nas páginas, que são percorridas em documentos curtos, como costumam ser os formulários.
    static func hasForm(_ document: PDFDocument) -> Bool {
        if let catalog = document.documentRef?.catalog {
            var form: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form) { return true }
        }
        guard document.pageCount <= scanLimit else { return false }
        return (0..<document.pageCount).contains { index in
            document.page(at: index)?.annotations.contains { $0.type == "Widget" } == true
        }
    }

    /// Valor de cada campo, pela página, pela posição e pelo nome.
    static func values(of document: PDFDocument) -> [String: String] {
        var values: [String: String] = [:]
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for (position, widget) in page.annotations.enumerated() where widget.type == "Widget" {
                let key = "\(index)#\(position)#\(widget.fieldName ?? "")"
                values[key] = "\(widget.widgetStringValue ?? "")#\(widget.buttonWidgetState.rawValue)"
            }
        }
        return values
    }
}

/// Editor da nota, num balão sobre o ícone. O texto vale ao fechar o balão.
@MainActor
final class PDFNoteEditor: NSViewController, NSPopoverDelegate, NSTextViewDelegate {
    private let textView = NSTextView()
    private let initialText: String
    private let onClose: (String) -> Void
    private let popover = NSPopover()
    private var finished = false
    /// O Desfazer do texto fica no balão; o do PDF guarda a nota inteira quando ele fecha.
    private let textUndo = UndoManager()

    init(text: String, onClose: @escaping (String) -> Void) {
        initialText = text
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("O editor de notas é criado por código.") }

    override func loadView() {
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 260, height: 150))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        textView.frame = scroll.bounds
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.allowsUndo = true
        textView.delegate = self
        textView.font = .systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.drawsBackground = false
        textView.string = initialText
        textView.setAccessibilityLabel("Texto da nota")
        scroll.documentView = textView
        view = scroll
    }

    func show(relativeTo rect: CGRect, of view: NSView) {
        popover.contentViewController = self
        popover.behavior = .transient
        popover.delegate = self
        popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
        // O texto fica na janela do balão, e não na do PDF: é ela que precisa receber o teclado.
        if let window = textView.window {
            window.makeKey()
            window.makeFirstResponder(textView)
        }
        textView.selectAll(nil)
    }

    /// O texto do balão recebe o que é digitado.
    var isReceivingText: Bool { textView.window?.firstResponder === textView }

    func undoManager(for view: NSTextView) -> UndoManager? { textUndo }

    func popoverDidClose(_ notification: Notification) {
        finish()
    }

    /// Fecha o balão e entrega o texto; `text` troca o que foi digitado.
    func finish(with text: String? = nil) {
        guard !finished else { return }
        finished = true
        if let text { textView.string = text }
        if popover.isShown { popover.close() }
        onClose(textView.string.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Item de menu que executa um bloco.
final class PDFMenuAction: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        target = self
    }

    required init(coder: NSCoder) { fatalError("Itens criados por código.") }

    @objc private func run() { handler() }
}
