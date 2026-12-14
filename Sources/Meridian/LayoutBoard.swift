import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Arranjos

/// Como as imagens dividem o espaço da janela. Todos preenchem a área inteira, sem buracos.
enum BoardArrangement: String, CaseIterable, Identifiable {
    case grid, columns, rows, mosaic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grid: "Grade"
        case .columns: "Colunas"
        case .rows: "Linhas"
        case .mosaic: "Mosaico"
        }
    }

    var symbol: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .columns: "rectangle.split.3x1"
        case .rows: "rectangle.split.1x2"
        case .mosaic: "rectangle.3.group"
        }
    }
}

/// Lado de um quadro onde outro é solto: nas bordas ele se encaixa ao lado; no centro os dois trocam de lugar.
enum BoardDropEdge {
    case left, right, top, bottom, center

    static func at(_ point: CGPoint, in rect: CGRect) -> BoardDropEdge {
        let u = (point.x - rect.minX) / max(rect.width, 1)
        let v = (point.y - rect.minY) / max(rect.height, 1)
        if abs(u - 0.5) < 0.2 && abs(v - 0.5) < 0.2 { return .center }
        let distances: [(BoardDropEdge, CGFloat)] = [(.left, u), (.right, 1 - u), (.top, v), (.bottom, 1 - v)]
        return distances.min { $0.1 < $1.1 }!.0
    }

    /// Onde o quadro movido vai ficar, para mostrar antes de soltar.
    func preview(in rect: CGRect) -> CGRect {
        switch self {
        case .center: rect
        case .left: CGRect(x: rect.minX, y: rect.minY, width: rect.width / 2, height: rect.height)
        case .right: CGRect(x: rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height)
        case .top: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height / 2)
        case .bottom: CGRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2)
        }
    }
}

/// O layout é uma árvore de divisões: cada divisão corta seu espaço lado a lado ou de cima para baixo,
/// em frações que somam 1. Arrastar uma divisória só muda as frações daquela divisão; o resto acompanha.
indirect enum BoardNode: Equatable {
    case leaf(UUID)
    case split(sideBySide: Bool, children: [BoardNode], fractions: [CGFloat])

    var leafIDs: [UUID] {
        switch self {
        case .leaf(let id): [id]
        case .split(_, let children, _): children.flatMap(\.leafIDs)
        }
    }

    /// Tira um quadro; a divisão que fica com um só filho some e o filho ocupa o lugar dela.
    func removing(_ id: UUID) -> BoardNode? {
        switch self {
        case .leaf(let leaf):
            return leaf == id ? nil : self
        case .split(let sideBySide, let children, let fractions):
            var kept: [BoardNode] = []
            var keptFractions: [CGFloat] = []
            for (child, fraction) in zip(children, fractions) {
                if let child = child.removing(id) {
                    kept.append(child)
                    keptFractions.append(fraction)
                }
            }
            if kept.count <= 1 { return kept.first }
            let total = keptFractions.reduce(0, +)
            return .split(sideBySide: sideBySide, children: kept, fractions: keptFractions.map { $0 / total })
        }
    }

    func replacingLeaf(_ id: UUID, with node: BoardNode) -> BoardNode {
        switch self {
        case .leaf(let leaf): return leaf == id ? node : self
        case .split(let sideBySide, let children, let fractions):
            return .split(sideBySide: sideBySide, children: children.map { $0.replacingLeaf(id, with: node) }, fractions: fractions)
        }
    }

    func fractions(at path: ArraySlice<Int>) -> [CGFloat]? {
        guard case .split(_, let children, let fractions) = self else { return nil }
        guard let first = path.first else { return fractions }
        return children.indices.contains(first) ? children[first].fractions(at: path.dropFirst()) : nil
    }

    func settingFractions(_ new: [CGFloat], at path: ArraySlice<Int>) -> BoardNode {
        guard case .split(let sideBySide, var children, let fractions) = self else { return self }
        guard let first = path.first else {
            return .split(sideBySide: sideBySide, children: children, fractions: new.count == fractions.count ? new : fractions)
        }
        guard children.indices.contains(first) else { return self }
        children[first] = children[first].settingFractions(new, at: path.dropFirst())
        return .split(sideBySide: sideBySide, children: children, fractions: fractions)
    }
}

/// Divisória arrastável entre dois filhos vizinhos de uma divisão.
struct BoardDivider: Identifiable {
    let path: [Int]
    let index: Int
    let sideBySide: Bool
    /// Área de toque, já centrada no vão entre os quadros.
    let handle: CGRect
    /// Comprimento da divisão no eixo em que a divisória anda, para converter pontos em fração.
    let length: CGFloat

    var id: String { path.map(String.init).joined(separator: ".") + "#\(index)" }
}

enum BoardLayout {
    static let gap: CGFloat = 3

    static func build(_ ids: [UUID], arrangement: BoardArrangement, size: CGSize, seed: UInt64) -> BoardNode? {
        guard !ids.isEmpty else { return nil }
        let area = CGSize(width: max(size.width, 1), height: max(size.height, 1))
        switch arrangement {
        case .columns: return strip(ids, sideBySide: true)
        case .rows: return strip(ids, sideBySide: false)
        case .grid: return grid(ids, in: area)
        case .mosaic:
            var random = SeededRandom(seed: seed)
            return mosaic(ids[...], in: area, random: &random)
        }
    }

    private static func strip(_ ids: [UUID], sideBySide: Bool) -> BoardNode {
        ids.count == 1 ? .leaf(ids[0])
            : .split(sideBySide: sideBySide, children: ids.map { .leaf($0) },
                     fractions: Array(repeating: 1 / CGFloat(ids.count), count: ids.count))
    }

    /// Escolhe o número de linhas que deixa as células mais perto de 3:2; as linhas de cima recebem as sobras.
    private static func grid(_ ids: [UUID], in size: CGSize) -> BoardNode {
        let count = ids.count
        var rows = 1
        var bestScore = CGFloat.infinity
        for candidate in 1...count {
            let perRow = Int((Double(count) / Double(candidate)).rounded(.up))
            let aspect = (size.width / CGFloat(perRow)) / (size.height / CGFloat(candidate))
            let score = abs(log(aspect / 1.5))
            if score < bestScore { rows = candidate; bestScore = score }
        }
        var lines: [BoardNode] = []
        var start = 0
        for row in 0..<rows {
            let inRow = count / rows + (row < count % rows ? 1 : 0)
            lines.append(strip(Array(ids[start..<start + inRow]), sideBySide: true))
            start += inRow
        }
        return lines.count == 1 ? lines[0]
            : .split(sideBySide: false, children: lines, fractions: Array(repeating: 1 / CGFloat(rows), count: rows))
    }

    /// Corta a área em duas de forma aleatória, várias vezes, até sobrar um quadro por imagem.
    private static func mosaic(_ ids: ArraySlice<UUID>, in size: CGSize, random: inout SeededRandom) -> BoardNode {
        let count = ids.count
        guard count > 1 else { return .leaf(ids.first!) }
        let first = max(1, min(count - 1, count / 2 + Int(random.next(in: -0.49...0.49) * Double(count) * 0.5)))
        // Corta geralmente no lado mais comprido, às vezes no outro, para dar o ar bagunçado.
        let longSide = size.width >= size.height
        let sideBySide = random.next(in: 0...1) < 0.8 ? longSide : !longSide
        let share = CGFloat(first) / CGFloat(count) * CGFloat(random.next(in: 0.78...1.22))
        let ratio = min(0.8, max(0.2, share))
        let a = sideBySide ? CGSize(width: size.width * ratio, height: size.height) : CGSize(width: size.width, height: size.height * ratio)
        let b = sideBySide ? CGSize(width: size.width - a.width, height: size.height) : CGSize(width: size.width, height: size.height - a.height)
        let split = ids.startIndex + first
        return .split(sideBySide: sideBySide,
                      children: [mosaic(ids[..<split], in: a, random: &random), mosaic(ids[split...], in: b, random: &random)],
                      fractions: [ratio, 1 - ratio])
    }

    struct Resolved {
        var frames: [UUID: CGRect] = [:]
        var dividers: [BoardDivider] = []
    }

    /// Converte a árvore em retângulos (origem no canto superior esquerdo) e divisórias.
    static func resolve(_ node: BoardNode, in rect: CGRect) -> Resolved {
        var result = Resolved()
        resolve(node, in: rect, path: [], into: &result)
        return result
    }

    private static func resolve(_ node: BoardNode, in rect: CGRect, path: [Int], into result: inout Resolved) {
        switch node {
        case .leaf(let id):
            // Meio vão de cada lado: o espaço entre vizinhos fica igual a `gap`.
            result.frames[id] = rect.insetBy(dx: gap / 2, dy: gap / 2)
        case .split(let sideBySide, let children, let fractions):
            let length = sideBySide ? rect.width : rect.height
            var cursor: CGFloat = 0
            for (index, child) in children.enumerated() {
                let size = length * fractions[index]
                let childRect = sideBySide
                    ? CGRect(x: rect.minX + cursor, y: rect.minY, width: size, height: rect.height)
                    : CGRect(x: rect.minX, y: rect.minY + cursor, width: rect.width, height: size)
                resolve(child, in: childRect, path: path + [index], into: &result)
                cursor += size
                if index < children.count - 1 {
                    let thickness: CGFloat = 12
                    let handle = sideBySide
                        ? CGRect(x: rect.minX + cursor - thickness / 2, y: rect.minY, width: thickness, height: rect.height)
                        : CGRect(x: rect.minX, y: rect.minY + cursor - thickness / 2, width: rect.width, height: thickness)
                    result.dividers.append(BoardDivider(path: path, index: index, sideBySide: sideBySide,
                                                        handle: handle, length: length))
                }
            }
        }
    }
}

/// SplitMix64: o mesmo número sempre gera o mesmo mosaico, para o layout não mudar ao redimensionar.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func next(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + Double(next() >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
    }
}

// MARK: - Modelo

/// Um quadro do layout. O id não muda quando a imagem é trocada, para o quadro manter o lugar.
struct BoardSlot: Identifiable, Equatable {
    let id: UUID
    var entry: MediaEntry
}

@MainActor
final class LayoutBoardModel: ObservableObject {
    @Published private(set) var slots: [BoardSlot] = []
    @Published private(set) var tree: BoardNode?
    @Published var arrangement: BoardArrangement {
        didSet {
            UserDefaults.standard.set(arrangement.rawValue, forKey: "LayoutBoardArrangement")
            rebuild()
        }
    }
    @Published var fills: Bool {
        didSet { UserDefaults.standard.set(fills, forKey: "LayoutBoardFills") }
    }
    @Published private(set) var seed = UInt64.random(in: 0...UInt64.max)
    /// Muda para pedir a todas as células que voltem ao zoom inicial.
    @Published private(set) var resetToken = 0
    @Published var isChoosing = false
    /// Quadro cuja imagem está sendo trocada.
    @Published var replacingSlot: UUID?
    /// Imagens que o seletor oferece: a pasta de onde o layout foi aberto e o que mais for adicionado.
    @Published private(set) var candidates: [MediaEntry]
    let folderName: String?
    /// Tamanho atual da área; usado só ao montar um arranjo novo (grade e mosaico dependem da proporção).
    var boardSize = CGSize(width: 1200, height: 760)
    var onMoveToScreen: ((NSScreen, Bool) -> Void)?

    var entries: [MediaEntry] { slots.map(\.entry) }

    init(candidates: [MediaEntry], folderName: String?) {
        self.candidates = candidates
        self.folderName = folderName
        let defaults = UserDefaults.standard
        arrangement = BoardArrangement(rawValue: defaults.string(forKey: "LayoutBoardArrangement") ?? "") ?? .grid
        fills = defaults.object(forKey: "LayoutBoardFills") as? Bool ?? true
    }

    /// Monta um arranjo novo do zero, descartando os ajustes feitos à mão.
    func rebuild() {
        tree = BoardLayout.build(slots.map(\.id), arrangement: arrangement, size: boardSize, seed: seed)
    }

    func setEntries(_ entries: [MediaEntry]) {
        slots = entries.map { BoardSlot(id: UUID(), entry: $0) }
        rebuild()
    }

    func append(_ entries: [MediaEntry]) {
        guard !entries.isEmpty else { return }
        slots.append(contentsOf: entries.map { BoardSlot(id: UUID(), entry: $0) })
        rebuild()
    }

    func shuffle() {
        seed = UInt64.random(in: 0...UInt64.max)
        slots.shuffle()
        rebuild()
    }

    func resetZoom() { resetToken += 1 }

    func remove(_ id: UUID) {
        slots.removeAll { $0.id == id }
        tree = tree?.removing(id)
    }

    func replace(_ id: UUID, with entry: MediaEntry) {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return }
        slots[index].entry = entry
    }

    func fractions(at path: [Int]) -> [CGFloat]? { tree?.fractions(at: path[...]) }

    func setFractions(_ fractions: [CGFloat], at path: [Int]) {
        tree = tree?.settingFractions(fractions, at: path[...])
    }

    /// Leva o quadro `id` para junto de `target`: ao lado dele, dividindo o espaço ao meio, ou no lugar dele.
    func move(_ id: UUID, onto target: UUID, edge: BoardDropEdge) {
        guard id != target, var tree else { return }
        if edge == .center {
            let placeholder = UUID()
            tree = tree.replacingLeaf(id, with: .leaf(placeholder))
                .replacingLeaf(target, with: .leaf(id))
                .replacingLeaf(placeholder, with: .leaf(target))
        } else {
            guard let pruned = tree.removing(id) else { return }
            let first = edge == .left || edge == .top
            let pair: [BoardNode] = first ? [.leaf(id), .leaf(target)] : [.leaf(target), .leaf(id)]
            tree = pruned.replacingLeaf(target, with: .split(sideBySide: edge == .left || edge == .right,
                                                             children: pair, fractions: [0.5, 0.5]))
        }
        self.tree = tree
    }

    func addCandidates(_ entries: [MediaEntry]) {
        let known = Set(candidates)
        candidates.append(contentsOf: entries.filter { !known.contains($0) })
    }

    /// Lê arquivos e pastas (sem entrar em subpastas) e devolve só as imagens.
    static func images(at urls: [URL]) -> [MediaEntry] {
        var result: [MediaEntry] = []
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if let contents = try? ImageLibrary.read(url) {
                    result.append(contentsOf: contents.entries.filter { $0.kind == .image })
                }
            } else if let entry = ImageLibrary.inspectFile(url), entry.kind == .image {
                result.append(entry)
            }
        }
        return result
    }

    func chooseFiles(in window: NSWindow?, multiple: Bool = true, completion: @escaping ([MediaEntry]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = multiple
        panel.allowedContentTypes = multiple ? [.image, .folder] : [.image]
        panel.prompt = multiple ? "Adicionar" : "Usar imagem"
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let self else { return }
            let entries = Self.images(at: panel.urls)
            self.addCandidates(entries)
            completion(entries)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handle) } else { panel.begin(completionHandler: handle) }
    }
}

// MARK: - Janela

@MainActor
final class LayoutBoardController: NSWindowController, NSWindowDelegate {
    let model: LayoutBoardModel
    var onClose: ((LayoutBoardController) -> Void)?
    private var pendingScreen: NSScreen?

    init(candidates: [MediaEntry], selected: [MediaEntry], folderName: String?) {
        model = LayoutBoardModel(candidates: candidates, folderName: folderName)
        model.setEntries(selected)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = folderName.map { "Layout — \($0)" } ?? "Layout"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed
        let content = NSHostingView(rootView: LayoutBoardView(model: model).frame(minWidth: 480, minHeight: 320))
        content.safeAreaRegions = []
        content.sizingOptions = [.minSize]
        window.contentView = content
        super.init(window: window)
        window.delegate = self
        model.onMoveToScreen = { [weak self] screen, fullScreen in self?.show(on: screen, fullScreen: fullScreen) }
    }

    required init?(coder: NSCoder) {
        fatalError("O Meridian cria suas janelas por código.")
    }

    /// Leva a janela para `screen`; com `fullScreen`, ocupa a tela inteira daquele monitor.
    func show(on screen: NSScreen?, fullScreen: Bool) {
        guard let window else { return }
        let target = screen ?? window.screen ?? NSScreen.main
        if window.styleMask.contains(.fullScreen) {
            guard target !== window.screen || !fullScreen else { return }
            // Só dá para trocar de monitor fora da tela cheia: sai, move e volta.
            pendingScreen = target
            pendingFullScreen = fullScreen
            window.toggleFullScreen(nil)
            return
        }
        if let target {
            let visible = target.visibleFrame
            let size = CGSize(width: min(window.frame.width, visible.width - 40), height: min(window.frame.height, visible.height - 40))
            window.setFrame(CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                                   width: size.width, height: size.height), display: false)
        }
        window.makeKeyAndOrderFront(nil)
        if fullScreen { window.toggleFullScreen(nil) }
    }

    private var pendingFullScreen = false

    func windowDidExitFullScreen(_ notification: Notification) {
        guard let screen = pendingScreen else { return }
        pendingScreen = nil
        DispatchQueue.main.async { self.show(on: screen, fullScreen: self.pendingFullScreen) }
    }

    func windowWillClose(_ notification: Notification) {
        onClose?(self)
    }
}

// MARK: - Interface

struct LayoutBoardView: View {
    @ObservedObject var model: LayoutBoardModel
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var overControls = false
    @State private var hoveredSlot: UUID?
    @State private var moving: UUID?
    @State private var movePoint: CGPoint?

    private static let spring = Animation.spring(response: 0.42, dampingFraction: 0.86)

    var body: some View {
        GeometryReader { proxy in
            let resolved = model.tree.map { BoardLayout.resolve($0, in: CGRect(origin: .zero, size: proxy.size)) }
                ?? BoardLayout.Resolved()
            let drop = dropTarget(in: resolved)
            ZStack(alignment: .topLeading) {
                Color.black
                ForEach(model.slots) { slot in
                    if let frame = resolved.frames[slot.id] {
                        tile(slot, frame: frame)
                    }
                }
                ForEach(resolved.dividers) { divider in
                    DividerHandle(divider: divider, model: model)
                }
                if let drop {
                    let rect = drop.edge.preview(in: drop.frame).insetBy(dx: 4, dy: 4)
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.white.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.85), lineWidth: 2))
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
                        .animation(.easeOut(duration: 0.12), value: rect)
                }
                if model.slots.isEmpty { emptyState.frame(width: proxy.size.width, height: proxy.size.height) }
            }
            .coordinateSpace(name: "board")
            .animation(Self.spring, value: model.slots.map(\.id))
            .animation(Self.spring, value: model.arrangement)
            .animation(Self.spring, value: model.seed)
            .onChange(of: proxy.size, initial: true) { _, size in model.boardSize = size }
        }
        .overlay(alignment: .top) {
            controls
                .padding(.top, 12)
                .opacity(controlsVisible || model.slots.isEmpty ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: controlsVisible)
                .onHover { overControls = $0; if $0 { showControls() } }
        }
        .onContinuousHover { phase in
            if case .active = phase { showControls() }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in addDropped(providers) }
        .ignoresSafeArea()
        .sheet(isPresented: $model.isChoosing) { LayoutChooser(model: model) }
        .sheet(isPresented: Binding(get: { model.replacingSlot != nil }, set: { if !$0 { model.replacingSlot = nil } })) {
            LayoutReplacer(model: model)
        }
        .onAppear { showControls() }
    }

    private func tile(_ slot: BoardSlot, frame: CGRect) -> some View {
        let showsHandle = hoveredSlot == slot.id || moving == slot.id
        return LayoutTile(entry: slot.entry, fills: model.fills, resetToken: model.resetToken,
                          onRemove: { withAnimation(Self.spring) { model.remove(slot.id) } },
                          onReplace: { model.replacingSlot = slot.id })
            .frame(width: max(1, frame.width), height: max(1, frame.height))
            .opacity(moving == slot.id ? 0.35 : 1)
            .overlay(alignment: .topLeading) {
                moveHandle(for: slot.id)
                    .padding(10)
                    .opacity(showsHandle ? 1 : 0)
                    .allowsHitTesting(showsHandle)
                    .animation(.easeOut(duration: 0.15), value: showsHandle)
            }
            .onHover { inside in
                if inside { hoveredSlot = slot.id } else if hoveredSlot == slot.id { hoveredSlot = nil }
            }
            .offset(x: frame.minX, y: frame.minY)
    }

    /// Alça para arrastar o quadro inteiro; arrastar a imagem em si só a desloca dentro do quadro.
    private func moveHandle(for id: UUID) -> some View {
        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(.ultraThinMaterial, in: Circle())
            .environment(\.colorScheme, .dark)
            .contentShape(Circle())
            .help("Arraste para mover o quadro. Solte na borda de outro para encaixar ao lado, ou no centro para trocar.")
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("board"))
                    .onChanged { value in
                        moving = id
                        movePoint = value.location
                    }
                    .onEnded { _ in
                        let resolved = model.tree.map { BoardLayout.resolve($0, in: CGRect(origin: .zero, size: model.boardSize)) }
                        if let resolved, let drop = dropTarget(in: resolved) {
                            withAnimation(Self.spring) { model.move(id, onto: drop.id, edge: drop.edge) }
                        }
                        moving = nil
                        movePoint = nil
                    }
            )
    }

    private func dropTarget(in resolved: BoardLayout.Resolved) -> (id: UUID, frame: CGRect, edge: BoardDropEdge)? {
        guard let moving, let point = movePoint,
              let (id, frame) = resolved.frames.first(where: { $0.key != moving && $0.value.contains(point) })
        else { return nil }
        return (id, frame, BoardDropEdge.at(point, in: frame))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.3.group").font(.system(size: 38, weight: .light))
            Text("Escolha as imagens do layout").font(.title3)
            Text("Ou arraste fotos para esta janela.").foregroundStyle(MeridianTheme.secondary)
            Button("Escolher imagens…") { model.isChoosing = true }.controlSize(.large)
        }
        .foregroundStyle(MeridianTheme.accent)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Picker("Arranjo", selection: $model.arrangement) {
                ForEach(BoardArrangement.allCases) { arrangement in
                    Image(systemName: arrangement.symbol).help(arrangement.title).tag(arrangement)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 168)
            button("shuffle", "Embaralhar ordem e mosaico") { model.shuffle() }
            button(model.fills ? "rectangle.arrowtriangle.2.inward" : "rectangle.arrowtriangle.2.outward",
                   model.fills ? "Mostrar imagens inteiras" : "Preencher as células") { model.fills.toggle() }
            button("arrow.counterclockwise", "Restaurar o zoom de todas") { model.resetZoom() }
            Divider().frame(height: 18)
            button("photo.on.rectangle.angled", "Escolher imagens…") { model.isChoosing = true }
            Menu {
                ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { index, screen in
                    Button("Tela cheia em \(screenName(screen, index))") { model.onMoveToScreen?(screen, true) }
                }
                Divider()
                ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { index, screen in
                    Button("Mover para \(screenName(screen, index))") { model.onMoveToScreen?(screen, false) }
                }
            } label: {
                Image(systemName: "display.2")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Escolher monitor")
            Text("\(model.slots.count)").monospacedDigit().foregroundStyle(MeridianTheme.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
    }

    private func button(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 22, height: 18) }
            .buttonStyle(.borderless)
            .foregroundStyle(MeridianTheme.accent)
            .help(help)
    }

    private func screenName(_ screen: NSScreen, _ index: Int) -> String {
        let name = screen.localizedName
        return NSScreen.screens.filter { $0.localizedName == name }.count > 1 ? "\(name) \(index + 1)" : name
    }

    private func showControls() {
        controlsVisible = true
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled, !overControls else { return }
            controlsVisible = false
        }
    }

    private func addDropped(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        for provider in fileProviders {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    let entries = LayoutBoardModel.images(at: [url])
                    model.addCandidates(entries)
                    let present = Set(model.entries)
                    withAnimation(Self.spring) { model.append(entries.filter { !present.contains($0) }) }
                }
            }
        }
        return true
    }
}

// MARK: - Seletor de imagens

struct LayoutChooser: View {
    @ObservedObject var model: LayoutBoardModel
    @State private var selection: [MediaEntry] = []
    @State private var screenIndex = 0
    @State private var fullScreen = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Imagens do layout").font(.headline)
                    Text(model.folderName.map { "Da pasta \($0) · \(selection.count) escolhidas" } ?? "\(selection.count) escolhidas")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Todas") { selection = model.candidates }
                Button("Nenhuma") { selection = [] }
                Button("Adicionar…") {
                    model.chooseFiles(in: NSApp.keyWindow) { entries in
                        let present = Set(selection)
                        selection.append(contentsOf: entries.filter { !present.contains($0) })
                    }
                }
            }
            if model.candidates.isEmpty {
                VStack(spacing: 8) {
                    Text("Nenhuma imagem por aqui ainda.")
                    Text("Use Adicionar… para escolher fotos ou uma pasta.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 8)], spacing: 8) {
                        ForEach(model.candidates) { entry in
                            ChooserThumbnail(entry: entry, order: selection.firstIndex(of: entry).map { $0 + 1 })
                                .onTapGesture { toggle(entry) }
                        }
                    }
                    .padding(2)
                }
            }
            HStack {
                if NSScreen.screens.count > 1 {
                    Picker("Monitor", selection: $screenIndex) {
                        ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { index, screen in
                            Text(screen.localizedName).tag(index)
                        }
                    }
                    .fixedSize()
                }
                Toggle("Tela cheia", isOn: $fullScreen)
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Montar layout") { apply() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 720, height: 540)
        .onAppear {
            selection = model.entries
            screenIndex = NSApp.keyWindow?.screen.flatMap { screen in NSScreen.screens.firstIndex { $0 === screen } } ?? 0
            fullScreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) == true || model.slots.isEmpty
        }
    }

    private func toggle(_ entry: MediaEntry) {
        if let index = selection.firstIndex(of: entry) { selection.remove(at: index) } else { selection.append(entry) }
    }

    private func apply() {
        model.setEntries(selection)
        dismiss()
        let screens = NSScreen.screens
        let screen = screens.indices.contains(screenIndex) ? screens[screenIndex] : nil
        // Espera a folha fechar antes de mexer na janela.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if let screen { model.onMoveToScreen?(screen, fullScreen) }
        }
    }
}

private struct ChooserThumbnail: View {
    let entry: MediaEntry
    let order: Int?
    var dimsUnselected = true
    var isCurrent = false
    @State private var image: CGImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Rectangle().fill(Color.white.opacity(0.06))
                .overlay {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    }
                }
                .clipped()
                .aspectRatio(1, contentMode: .fit)
                .opacity(order == nil && dimsUnselected ? 0.55 : 1)
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(order != nil || isCurrent ? Color.accentColor : Color.clear, lineWidth: 3))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            if let order {
                Text("\(order)")
                    .font(.caption.bold()).monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(Circle().fill(Color.accentColor))
                    .padding(5)
            }
        }
        .contentShape(Rectangle())
        .help(entry.name)
        .task(id: entry) { image = await ImageCache.shared.thumbnail(for: entry)?.image }
    }
}

/// Vão entre dois quadros vizinhos: arrastar muda o tamanho dos dois; duplo clique os deixa iguais.
private struct DividerHandle: View {
    let divider: BoardDivider
    @ObservedObject var model: LayoutBoardModel
    @State private var start: [CGFloat]?
    @State private var hovering = false

    var body: some View {
        let active = hovering || start != nil
        Color.clear
            .contentShape(Rectangle())
            .overlay {
                Capsule()
                    .fill(Color.white.opacity(active ? 0.75 : 0))
                    .frame(width: divider.sideBySide ? 3 : nil, height: divider.sideBySide ? nil : 3)
                    .padding(divider.sideBySide ? .vertical : .horizontal, 6)
                    .animation(.easeOut(duration: 0.12), value: active)
            }
            .frame(width: divider.handle.width, height: divider.handle.height)
            .onHover { inside in
                hovering = inside
                if inside {
                    (divider.sideBySide ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("board"))
                    .onChanged { value in
                        if start == nil { start = model.fractions(at: divider.path) }
                        guard let start, start.indices.contains(divider.index + 1), divider.length > 0 else { return }
                        let moved = divider.sideBySide ? value.translation.width : value.translation.height
                        model.setFractions(resized(start, by: moved / divider.length), at: divider.path)
                    }
                    .onEnded { _ in start = nil }
            )
            .onTapGesture(count: 2) {
                guard let fractions = model.fractions(at: divider.path), fractions.indices.contains(divider.index + 1) else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    model.setFractions(resized(fractions, equalizing: true), at: divider.path)
                }
            }
            .offset(x: divider.handle.minX, y: divider.handle.minY)
    }

    private func resized(_ fractions: [CGFloat], by delta: CGFloat = 0, equalizing: Bool = false) -> [CGFloat] {
        let i = divider.index
        let total = fractions[i] + fractions[i + 1]
        // Nenhum dos dois fica menor que uns 48 pontos.
        let minimum = min(total / 2, 48 / divider.length)
        let first = equalizing ? total / 2 : min(total - minimum, max(minimum, fractions[i] + delta))
        var result = fractions
        result[i] = first
        result[i + 1] = total - first
        return result
    }
}

/// Escolhe outra imagem para um quadro, mantendo o lugar e o tamanho dele.
struct LayoutReplacer: View {
    @ObservedObject var model: LayoutBoardModel
    @Environment(\.dismiss) private var dismiss

    private var current: MediaEntry? {
        model.slots.first { $0.id == model.replacingSlot }?.entry
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trocar imagem").font(.headline)
                    if let current { Text("No lugar de \(current.name)").font(.callout).foregroundStyle(.secondary) }
                }
                Spacer()
                Button("Outra imagem…") {
                    model.chooseFiles(in: NSApp.keyWindow, multiple: false) { entries in
                        if let entry = entries.first { pick(entry) }
                    }
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 8)], spacing: 8) {
                    ForEach(model.candidates) { entry in
                        ChooserThumbnail(entry: entry, order: nil, dimsUnselected: false, isCurrent: entry == current)
                            .onTapGesture { pick(entry) }
                    }
                }
                .padding(2)
            }
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 720, height: 520)
    }

    private func pick(_ entry: MediaEntry) {
        if let id = model.replacingSlot { model.replace(id, with: entry) }
        dismiss()
    }
}

// MARK: - Célula

struct LayoutTile: NSViewRepresentable {
    let entry: MediaEntry
    let fills: Bool
    let resetToken: Int
    let onRemove: () -> Void
    let onReplace: () -> Void

    func makeNSView(context: Context) -> LayoutTileView { LayoutTileView() }

    func updateNSView(_ view: LayoutTileView, context: Context) {
        view.onRemove = onRemove
        view.onReplace = onReplace
        view.show(entry, fills: fills, resetToken: resetToken)
    }
}

/// Uma imagem do layout, com zoom e deslocamento próprios.
final class LayoutTileView: NSView {
    var onRemove: (() -> Void)?
    var onReplace: (() -> Void)?
    private let imageLayer = CALayer()
    private var entry: MediaEntry?
    private var fills = true
    private var resetToken = 0
    private var preview: ImagePreview?
    private var loadedLimit = 0
    private var loadTask: Task<Void, Never>?
    /// Multiplica o tamanho base (preencher ou caber na célula). 1 é o enquadramento inicial.
    private var zoom: CGFloat = 1
    /// Deslocamento do centro da imagem em relação ao centro da célula, em pontos.
    private var offset = CGPoint.zero

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 0.04, alpha: 1).cgColor
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ entry: MediaEntry, fills: Bool, resetToken: Int) {
        toolTip = entry.name
        if entry != self.entry {
            self.entry = entry
            preview = ImageCache.shared.existingPreview(for: entry)
            imageLayer.contents = preview?.image
            loadedLimit = preview.map { Int(max($0.image.width, $0.image.height)) } ?? 0
            zoom = 1
            offset = .zero
            loadTask?.cancel()
            loadTask = nil
        }
        if fills != self.fills || resetToken != self.resetToken {
            self.fills = fills
            self.resetToken = resetToken
            zoom = 1
            offset = .zero
        }
        refresh()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        refresh()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        imageLayer.contentsScale = window?.backingScaleFactor ?? 2
        refresh()
    }

    private var baseRect: CGRect {
        guard let size = preview?.pixels, size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = fills ? max(bounds.width / size.width, bounds.height / size.height)
                          : min(bounds.width / size.width, bounds.height / size.height)
        return CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
    }

    private var displayedRect: CGRect {
        let base = baseRect
        let size = CGSize(width: base.width * zoom, height: base.height * zoom)
        return CGRect(x: bounds.midX + offset.x - size.width / 2, y: bounds.midY + offset.y - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func clampOffset() {
        let base = baseRect
        let slackX = max(0, (base.width * zoom - bounds.width) / 2)
        let slackY = max(0, (base.height * zoom - bounds.height) / 2)
        offset.x = min(slackX, max(-slackX, offset.x))
        offset.y = min(slackY, max(-slackY, offset.y))
    }

    private func refresh() {
        clampOffset()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = displayedRect
        CATransaction.commit()
        requestImage()
    }

    /// Pede uma versão com pixels suficientes para o tamanho em que a imagem aparece agora.
    private func requestImage() {
        guard let entry else { return }
        let scale = window?.backingScaleFactor ?? 2
        let shown = preview == nil ? max(bounds.width, bounds.height) : max(displayedRect.width, displayedRect.height)
        let wanted = min(6144, Int((shown * scale / 512).rounded(.up)) * 512)
        let original = preview.map { Int(max($0.pixels.width, $0.pixels.height)) } ?? .max
        let target = min(wanted, original)
        guard target > loadedLimit, loadTask == nil, wanted > 0 else { return }
        loadTask = Task { @MainActor [weak self] in
            if self?.preview != nil { try? await Task.sleep(for: .milliseconds(140)) }
            guard !Task.isCancelled else { return }
            let result = target <= ImageCache.previewLimit
                ? await ImageCache.shared.preview(for: entry)
                : await ImageCache.shared.detail(for: entry, maxPixel: target)
            guard let self, !Task.isCancelled, self.entry == entry else { return }
            self.loadTask = nil
            guard let result else { return }
            self.preview = result
            self.loadedLimit = max(target, Int(max(result.image.width, result.image.height)))
            self.imageLayer.contents = result.image
            self.refresh()
        }
    }

    // MARK: Gestos

    private func setZoom(_ value: CGFloat, around anchor: CGPoint) {
        let new = min(24, max(1, value))
        guard new != zoom else { return }
        let center = CGPoint(x: bounds.midX + offset.x, y: bounds.midY + offset.y)
        let factor = new / zoom
        offset.x = anchor.x - (anchor.x - center.x) * factor - bounds.midX
        offset.y = anchor.y - (anchor.y - center.y) * factor - bounds.midY
        zoom = new
        refresh()
    }

    override func magnify(with event: NSEvent) {
        setZoom(zoom * max(0.1, 1 + event.magnification), around: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            let amount = event.hasPreciseScrollingDeltas ? 0.012 : 0.12
            setZoom(zoom * exp(event.scrollingDeltaY * amount), around: convert(event.locationInWindow, from: nil))
        } else {
            offset.x += event.scrollingDeltaX
            offset.y += event.scrollingDeltaY
            refresh()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2 else { return }
        if zoom > 1.01 {
            zoom = 1
            offset = .zero
            NSAnimationContext.runAnimationGroup { _ in refreshAnimated() }
        } else {
            setZoom(2.5, around: convert(event.locationInWindow, from: nil))
        }
    }

    private func refreshAnimated() {
        clampOffset()
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.22)
        imageLayer.frame = displayedRect
        CATransaction.commit()
    }

    override func mouseDragged(with event: NSEvent) {
        offset.x += event.deltaX
        offset.y += event.deltaY
        refresh()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "Trocar imagem…", action: #selector(replaceImage), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Restaurar zoom", action: #selector(resetCamera), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Mostrar no Finder", action: #selector(revealInFinder), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Remover do layout", action: #selector(removeFromBoard), keyEquivalent: "").target = self
        return menu
    }

    @objc private func resetCamera() {
        zoom = 1
        offset = .zero
        refreshAnimated()
    }

    @objc private func revealInFinder() {
        if let url = entry?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    @objc private func removeFromBoard() { onRemove?() }

    @objc private func replaceImage() { onReplace?() }
}
