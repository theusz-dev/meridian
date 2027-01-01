import SwiftUI
import UniformTypeIdentifiers

private let backdrop = MeridianTheme.backdrop
private let muted = MeridianTheme.muted
private let secondary = MeridianTheme.secondary
private let accent = MeridianTheme.accent
private let hairline = Color.white.opacity(0.14)

struct ViewerView: View {
    @ObservedObject var model: ViewerModel
    @StateObject private var activity = ChromeActivity()
    @State private var dropTargeted = false
    @State private var showingInfo = false
    @State private var hoveringChrome = false
    @State private var ambient: CGImage?
    /// O campo de página do PDF está aberto: os controles ficam à vista até ele fechar.
    @State private var enteringPage = false
    /// O PDF atual terminou de abrir. Só serve para redesenhar os controles que dependem dele (girar, imprimir),
    /// já que o estado do PDF fica num objeto à parte.
    @State private var pdfReady = false
    /// O mesmo para o vídeo: verdadeiro quando há um quadro para salvar.
    @State private var videoReady = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let edge: CGFloat = 14
    private let panelWidth: CGFloat = 252
    private let cropIslandSpace: CGFloat = 76

    /// No modo leitura os controles ficam fora da tela, mesmo com o ponteiro em movimento.
    private var chromeVisible: Bool { !model.isReading && (activity.visible || model.current == nil) }

    /// No modo leitura, a barra de páginas só aparece com o campo de página aberto (⌥⌘G).
    private var pageBarVisible: Bool { chromeVisible || (model.isReading && enteringPage) }

    // Leem `pdfReady` para o SwiftUI redesenhar estes controles quando o PDF termina de abrir.
    private var canRotate: Bool { _ = pdfReady; return model.canRotate }
    private var rotatesPDFPages: Bool { _ = pdfReady; return model.canRotatePDFPages }
    private var canPrint: Bool { _ = pdfReady; return model.canPrint }
    private var canSaveCopy: Bool { _ = (pdfReady, videoReady); return model.canSaveCopy }

    private var chromePinned: Bool {
        if model.isReading { return enteringPage }
        return hoveringChrome || showingInfo || enteringPage || model.cropMode || model.isSidebarShown || model.saving
            || model.current == nil
    }

    var body: some View {
        GeometryReader { proxy in
            let dockInset = dockInset(width: proxy.size.width)
            ZStack {
                ambientBackdrop
                workspace(dockInset: dockInset)
                chrome(size: proxy.size, dockInset: dockInset)
                // A busca fica à vista enquanto estiver aberta, mesmo quando os outros controles somem.
                PDFSearchBar(search: model.pdfSearch)
                    .padding(.top, 46)
                    .padding(.leading, dockInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .padding(.top, model.windowTopInset)
        .background(backdrop)
        .background(PointerActivity(onMove: { activity.poke() }, onExit: { activity.leave() }))
        .preferredColorScheme(.dark)
        .tint(accent)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: chromeVisible)
        .onAppear { model.setSidebarOverlay(true) }
        .onChange(of: chromePinned, initial: true) { _, pinned in activity.setPinned(pinned) }
        .onChange(of: model.isPhotoOnly) { _, photoOnly in if photoOnly { activity.hideSoon() } }
        .onChange(of: model.isReading) { _, reading in
            if reading {
                showingInfo = false
                activity.hideCursor()
            }
        }
        .onChange(of: model.current?.url) { _, _ in showingInfo = false }
        .onReceive(model.pdf.$isEnteringPage) { enteringPage = $0 }
        .onReceive(model.pdf.$state) { pdfReady = $0.pageCount > 0 }
        .onReceive(model.video.$duration) { videoReady = $0 > 0 }
        .task(id: model.current) {
            // A página branca de um PDF deixaria o fundo claro demais; ele fica só com a cor do tema.
            guard let entry = model.current, entry.kind != .pdf else { ambient = nil; return }
            let thumbnail = await ImageCache.shared.thumbnail(for: entry)
            guard !Task.isCancelled else { return }
            let neutralThumbnail = thumbnail.flatMap { MeridianTheme.ambientImage($0.image) }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.6)) { ambient = neutralThumbnail }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: model.handleDrop)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: Fundo e imagem

    private var ambientBackdrop: some View {
        // A cor de fundo define o tamanho; a imagem desfocada só a cobre, sem influenciar o layout.
        Color.clear
            .overlay {
                if let ambient {
                    Image(decorative: ambient, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(1.15)
                        .blur(radius: 46, opaque: true)
                        .opacity(0.56)
                        .id(ObjectIdentifier(ambient))
                        .transition(.opacity)
                }
            }
            .overlay {
                RadialGradient(colors: [.black.opacity(0.08), .black.opacity(0.42)], center: .center, startRadius: 120, endRadius: 900)
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Espaço que a barra lateral ocupa ao lado de um PDF; zero quando ela flutua sobre o arquivo.
    private func dockInset(width: CGFloat) -> CGFloat {
        model.docksSidebar(width: width) ? min(panelWidth, width - 2 * edge) + edge : 0
    }

    private func workspace(dockInset: CGFloat) -> some View {
        let insets = NSEdgeInsets(top: 0, left: 0, bottom: model.cropMode ? cropIslandSpace : 0, right: 0)
        return ZStack {
            if let presented = model.presented {
                stage(for: presented, insets: insets)
                    .padding(.leading, presented.entry.kind == .pdf ? dockInset : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(presented.entry.name)
            } else {
                placeholder
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.presented != nil && model.preview == nil {
                PendingPhotoIndicator()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.trailing, edge)
                    .padding(.top, 52)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Escolhe o visualizador de acordo com o tipo do arquivo.
    @ViewBuilder
    private func stage(for presented: PresentedImage, insets: NSEdgeInsets) -> some View {
        let isCurrent = presented.entry == model.current
        switch presented.entry.kind {
        case .image:
            ImageCanvas(model: model, entry: presented.entry, preview: presented.preview, insets: insets, isCurrent: isCurrent)
        case .video:
            VideoStage(model: model, entry: presented.entry, preview: presented.preview, isCurrent: isCurrent)
                .id(presented.entry.url)
        case .pdf:
            PDFStage(model: model, entry: presented.entry, preview: presented.preview, isCurrent: isCurrent)
                .id(presented.entry.url)
        }
    }

    // MARK: Controles flutuantes

    /// Controles sobre o arquivo. A barra lateral e os avisos têm visibilidade própria: continuam no modo leitura.
    private func chrome(size: CGSize, dockInset: CGFloat) -> some View {
        let showsStrip = model.current != nil && model.visibleEntries.count > 1 && !model.cropMode && !model.isReading
        let stripSpace: CGFloat = showsStrip ? FilmStrip.height + edge + 10 : edge
        return ZStack {
            ZStack {
                WindowDragSurface(showsButtons: chromeVisible)
                    .frame(height: 44)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                if model.current != nil {
                    titlePill
                        .frame(maxWidth: max(size.width - 220, 120))
                        .padding(.top, 9)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }

                if model.current != nil && !model.cropMode {
                    toolColumn
                        .padding(.trailing, edge)
                        .padding(.vertical, 54)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                }
            }
            .revealed(chromeVisible)

            if model.isSidebarShown {
                if dockInset == 0 {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: model.closeSidebarOverlay)
                        .accessibilityHidden(true)
                }
                SidebarPanel(model: model, navigation: model.pdf)
                    .frame(width: min(panelWidth, size.width - 2 * edge))
                    .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.leading, edge)
                    .padding(.top, 44)
                    .padding(.bottom, stripSpace)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }

            if model.cropMode {
                cropIsland(width: size.width - 2 * edge)
                    .padding(.bottom, edge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .revealed(chromeVisible)
            } else if showsStrip {
                FilmStrip(model: model, maxWidth: size.width - 2 * edge - 120)
                    .padding(.bottom, edge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .revealed(chromeVisible)
            }

            if model.current != nil && !model.cropMode {
                MediaControls(model: model)
                    .padding(.bottom, stripSpace)
                    .padding(.leading, dockInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .onHover { hoveringChrome = $0 }
                    .revealed(pageBarVisible)
            }

            if let notice = model.notice {
                Label(notice, systemImage: model.noticeSymbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .glass(in: Capsule())
                    .padding(.bottom, model.cropMode ? cropIslandSpace : stripSpace)
                    .padding(.leading, dockInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.15), value: model.isSidebarShown)
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.15), value: model.cropMode)
    }

    private var titlePill: some View {
        HStack(spacing: 10) {
            if let current = model.current {
                Text(current.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(current.name)
                    .accessibilityAddTraits(.isHeader)
                if model.isCurrentPDFEdited {
                    Circle()
                        .fill(MeridianTheme.accent)
                        .frame(width: 6, height: 6)
                        .help("Alterações não salvas. Arquivo › Salvar (⌘S), ou Salvar cópia do PDF (⌥⇧⌘S) para manter o original.")
                        .accessibilityLabel("Alterações não salvas")
                }
                if let index = model.currentIndex {
                    Text("\(index + 1) de \(model.visibleEntries.count)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.62))
                        .fixedSize()
                        .accessibilityLabel("Arquivo \(index + 1) de \(model.visibleEntries.count)")
                }
            }
        }
        .padding(.horizontal, 15)
        .frame(height: 30)
        .contentShape(Capsule())
        .onTapGesture(count: 2, perform: model.fitWindowToImage)
        .help("Clique duas vezes para ajustar a janela ao arquivo")
        .glass(in: Capsule())
        .fixedSize(horizontal: false, vertical: true)
        .onHover { hoveringChrome = $0 }
    }

    private var toolColumn: some View {
        ViewThatFits(in: .vertical) {
            toolColumnContent(compact: false)
            toolColumnContent(compact: true)
        }
        .onHover { hoveringChrome = $0 }
    }

    private func toolColumnContent(compact: Bool) -> some View {
        VStack(spacing: 2) {
            if model.folder != nil {
                ToolIcon("square.grid.2x2", label: model.isSidebarShown ? "Ocultar barra lateral (⌥⌘S)" : "Mostrar barra lateral (⌥⌘S)",
                         active: model.isSidebarShown, action: model.toggleSidebar)
                columnSeparator
            }
            if compact {
                ZoomMenu(reading: model.cameraReading, changeCamera: model.changeCamera)
                    .disabled(!model.canZoom)
            } else {
                ToolIcon("plus.magnifyingglass", label: "Aumentar zoom (⌘+)") { model.changeCamera(.closer) }
                    .disabled(!model.canZoom)
                ZoomReadout(reading: model.cameraReading, changeCamera: model.changeCamera)
                    .disabled(!model.canZoom)
                ToolIcon("minus.magnifyingglass", label: "Diminuir zoom (⌘−)") { model.changeCamera(.farther) }
                    .disabled(!model.canZoom)
            }
            ToolIcon("arrow.up.left.and.arrow.down.right", label: "Ajustar janela ao arquivo (⌥⌘0)", action: model.fitWindowToImage)
                .disabled(!model.canFitWindow)
            ToolIcon("eyeglasses", label: "Modo leitura: só o arquivo na tela (⌥⌘R)", action: model.toggleReading)
                .disabled(!model.canRead)
            columnSeparator
            if !compact {
                ToolIcon("rotate.left", label: rotatesPDFPages ? "Girar página à esquerda (⌘L)" : "Girar à esquerda (⌘L)") {
                    model.rotate(-1)
                }
                    .disabled(!canRotate)
            }
            ToolIcon("crop", label: "Recortar (⌘K)", action: model.startCrop)
                .disabled(!model.canCrop)
            if !compact {
                ToolIcon("trash", label: "Mover para o Lixo (⌘⌫)") { model.moveToTrash() }
                    .disabled(!model.canTrash)
            }
            if !compact, let current = model.current {
                ToolIcon("rectangle.split.2x1", label: "Abrir em outra janela para comparar (⇧⌘N)") {
                    model.openInNewWindow(current.url)
                }
            }
            columnSeparator
            ToolIcon("info.circle", label: "Informações do arquivo", active: showingInfo) { showingInfo.toggle() }
                .disabled(model.preview == nil)
                .popover(isPresented: $showingInfo, arrowEdge: .leading) { imageInfo }
            moreMenu(compact: compact)
        }
        .padding(4)
        .glass(in: Capsule())
    }

    private var columnSeparator: some View {
        Rectangle().fill(hairline).frame(width: 16, height: 0.5).padding(.vertical, 4)
    }

    private func moreMenu(compact: Bool) -> some View {
        Menu {
            Button("Abrir pasta…", action: model.chooseFolder)
            Button("Abrir arquivos…", action: model.chooseImage)
            if let current = model.current {
                Button("Abrir em nova janela") { model.openInNewWindow(current.url) }
                Button("Abrir em nova aba") { model.openInNewTab(current.url) }
            }
            Button("Atualizar pasta", action: model.refresh)
                .disabled(model.folder == nil)
            Divider()
            Button("Ajustar janela ao arquivo", action: model.fitWindowToImage)
                .disabled(!model.canFitWindow)
            if compact {
                Button(rotatesPDFPages ? "Girar página à esquerda" : "Girar à esquerda") { model.rotate(-1) }
                    .disabled(!canRotate)
            }
            Button(rotatesPDFPages ? "Girar página à direita" : "Girar à direita") { model.rotate(1) }
                .disabled(!canRotate)
            Button(ViewerModel.saveCopyTitle(for: model.current?.kind), action: model.saveCopy)
                .disabled(!canSaveCopy)
            if model.current?.kind == .pdf {
                Button("Imprimir…", action: model.pdf.printDocument)
                    .disabled(!canPrint)
            }
            Button("Mostrar no Finder", action: model.reveal)
                .disabled(model.folder == nil)
            Divider()
            Button("Mover para o Lixo") { model.moveToTrash() }
                .disabled(!model.canTrash)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .regular))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 32, height: 32)
        .clipped()
        .help("Mais ações")
        .accessibilityLabel("Mais ações")
    }

    private var imageInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let preview = model.preview, let current = model.current {
                Text(current.name)
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                switch current.kind {
                case .image:
                    LabeledContent("Dimensões", value: "\(Int(model.orientedSize.width)) × \(Int(model.orientedSize.height)) px")
                    LabeledContent("Formato", value: preview.format)
                case .video:
                    LabeledContent("Resolução", value: "\(Int(preview.pixels.width)) × \(Int(preview.pixels.height))")
                    if let caption = preview.caption { LabeledContent("Duração", value: caption) }
                    LabeledContent("Formato", value: preview.format)
                case .pdf:
                    PDFInfoRows(navigation: model.pdf, preview: preview)
                }
                if let bytes = current.bytes {
                    LabeledContent("Tamanho", value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                }
            }
        }
        .font(.system(size: 12))
        .frame(width: 240)
        .padding(14)
    }

    // MARK: Recorte

    private func cropIsland(width: CGFloat) -> some View {
        let crop = model.cropPixels
        return HStack(spacing: 4) {
            ToolIcon("xmark", label: "Cancelar recorte (Esc)", action: model.stopCrop)
            islandSeparator
            if width < 680 { cropRatioMenu } else { cropRatioButtons }
            if width >= 560 {
                Text("\(Int(crop.width)) × \(Int(crop.height))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
            }
            islandSeparator
            // Na janela mais estreita, o giro fica só nos atalhos e no menu Editar.
            if width >= 400 {
                ToolIcon("rotate.left", label: "Girar à esquerda (⌘L)") { model.rotate(-1) }
                    .disabled(!model.canRotate)
                if width >= 460 {
                    ToolIcon("rotate.right", label: "Girar à direita (⇧⌘L)") { model.rotate(1) }
                        .disabled(!model.canRotate)
                }
                islandSeparator
            }
            ToolIcon("arrow.counterclockwise", label: "Redefinir recorte", action: model.resetCrop)
            if width >= 800 {
                Button("Substituir original", action: model.replaceOriginal)
                    .buttonStyle(QuietButton())
                    .fixedSize()
                    .disabled(!model.canReplaceOriginal)
                    .help(replaceHelp)
            } else {
                ToolIcon("square.and.arrow.down", label: replaceHelp, action: model.replaceOriginal)
                    .disabled(!model.canReplaceOriginal)
            }
            Button(action: model.saveCopy) {
                Label(model.saving ? "Salvando…" : width >= 400 ? "Salvar cópia" : "Cópia", systemImage: "checkmark")
            }
            .buttonStyle(AccentButton())
            .fixedSize()
            .disabled(model.saving || crop.isEmpty)
            .help("Salvar o recorte como uma cópia (⇧⌘S)")
        }
        .padding(5)
        .glass(in: Capsule())
        .fixedSize()
        .onHover { hoveringChrome = $0 }
    }

    private var replaceHelp: String {
        model.canReplaceOriginal || model.saving ? "Substituir o original pelo recorte (⌘S)"
            : "Este formato não pode ser substituído; use Salvar cópia"
    }

    private var islandSeparator: some View {
        Rectangle().fill(hairline).frame(width: 0.5, height: 18).padding(.horizontal, 4)
    }

    private var cropRatioButtons: some View {
        HStack(spacing: 2) {
            ForEach(CropRatio.allCases) { ratio in
                Button(ratio.rawValue) { model.setRatio(ratio) }
                    .buttonStyle(QuietButton(active: model.cropRatio == ratio, inset: 9))
                    .accessibilityAddTraits(model.cropRatio == ratio ? .isSelected : [])
            }
        }
        .fixedSize()
    }

    private var cropRatioMenu: some View {
        Menu {
            ForEach(CropRatio.allCases) { ratio in
                Button {
                    model.setRatio(ratio)
                } label: {
                    if model.cropRatio == ratio {
                        Label(ratio.rawValue, systemImage: "checkmark")
                    } else {
                        Text(ratio.rawValue)
                    }
                }
            }
        } label: {
            Label(model.cropRatio.rawValue, systemImage: "aspectratio")
                .font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 6)
        .accessibilityLabel("Proporção do recorte, \(model.cropRatio.rawValue)")
    }

    // MARK: Estados vazios

    @ViewBuilder
    private var placeholder: some View {
        if model.opening || (model.current != nil && !model.previewFailed) {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Carregando arquivo")
        } else if model.previewFailed {
            message(icon: "exclamationmark.triangle", title: "Arquivo indisponível",
                    detail: "Não foi possível ler o arquivo selecionado.")
        } else if model.folder == nil {
            welcome
        } else if model.entries.isEmpty {
            message(icon: "photo.on.rectangle", title: "Nada para mostrar nesta pasta",
                    detail: "Nenhuma foto, vídeo ou PDF compatível foi encontrado.", action: model.chooseFolder)
        } else {
            message(icon: "magnifyingglass", title: "Nenhum arquivo encontrado",
                    detail: "Experimente outro nome ou extensão.")
        }
    }

    private var welcome: some View {
        ViewThatFits(in: .vertical) {
            welcomeContent(compact: false)
            welcomeContent(compact: true)
        }
    }

    private func welcomeContent(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if !compact {
                WelcomeArtwork()
                    .frame(width: 224, height: 153)
                    .accessibilityHidden(true)
                    .padding(.bottom, 23)
            }
            Text("Abra uma pasta de fotos")
                .font(.system(size: compact ? 22 : 26, weight: .semibold))
                .tracking(-0.65)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text("Arraste fotos, vídeos ou uma pasta para começar.")
                .font(.system(size: 13))
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            Button(action: model.chooseFolder) {
                Label("Escolher pasta", systemImage: "folder")
                    .padding(.horizontal, 3)
            }
            .buttonStyle(AccentButton())
            .padding(.top, compact ? 16 : 22)
            Button("Abrir arquivos…", action: model.chooseImage)
                .buttonStyle(.plain)
                .foregroundStyle(muted)
                .font(.system(size: 12, weight: .medium))
                .padding(.top, 13)
        }
        .padding(compact ? 14 : 24)
    }

    private func message(icon: String, title: String, detail: String, action: (() -> Void)? = nil) -> some View {
        VStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 20, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(muted)
            if let action {
                Button("Escolher outra pasta", action: action).buttonStyle(QuietButton()).padding(.top, 4)
            }
        }
        .multilineTextAlignment(.center)
        .padding()
    }
}

// MARK: - Visibilidade dos controles

/// Mostra os controles enquanto o ponteiro se move e os esconde depois de um tempo parado.
@MainActor
final class ChromeActivity: ObservableObject {
    @Published private(set) var visible = true
    private var pinned = false
    private var pointerInside = false
    private var deadline = Date.distantFuture
    private var timer: Task<Void, Never>?

    private let idleDelay: TimeInterval = 2.4

    func poke() {
        pointerInside = true
        if !visible { visible = true }
        schedule(in: idleDelay)
    }

    func leave() {
        pointerInside = false
        schedule(in: 0.6)
    }

    func hideSoon() {
        schedule(in: 0.25)
    }

    /// Esconde o ponteiro parado sobre a janela; ele volta ao se mexer.
    func hideCursor() {
        if pointerInside { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    func setPinned(_ pinned: Bool) {
        self.pinned = pinned
        if pinned {
            if !visible { visible = true }
        } else {
            schedule(in: idleDelay)
        }
    }

    private func schedule(in delay: TimeInterval) {
        deadline = Date(timeIntervalSinceNow: delay)
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while true {
                guard let remaining = self?.deadline.timeIntervalSinceNow else { return }
                if remaining > 0 {
                    try? await Task.sleep(for: .seconds(remaining))
                    if Task.isCancelled { return }
                    continue
                }
                self?.expire()
                return
            }
        }
    }

    private func expire() {
        timer = nil
        guard !pinned, visible else { return }
        visible = false
        if pointerInside { NSCursor.setHiddenUntilMouseMoves(true) }
    }
}

/// Observa o movimento do ponteiro na janela sem interceptar cliques.
private struct PointerActivity: NSViewRepresentable {
    let onMove: () -> Void
    let onExit: () -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView() }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.onMove = onMove
        view.onExit = onExit
    }

    final class TrackingView: NSView {
        var onMove: (() -> Void)?
        var onExit: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self))
        }

        override func mouseEntered(with event: NSEvent) { onMove?() }
        override func mouseExited(with event: NSEvent) { onExit?() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard let window else { return }
            window.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
                if let self, event.window === self.window { self.onMove?() }
                return event
            }
        }
    }
}

extension View {
    /// Mostra ou esconde um grupo de controles, sem tirá-lo do layout.
    fileprivate func revealed(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}

// MARK: - Vidro

extension View {
    /// Vidro líquido do sistema no macOS 26 ou posterior, com um material translúcido nas versões anteriores.
    @ViewBuilder
    fileprivate func glass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            materialGlass(in: shape)
        }
        #else
        materialGlass(in: shape)
        #endif
    }

    private func materialGlass<S: Shape>(in shape: S) -> some View {
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.stroke(Color.white.opacity(0.16), lineWidth: 0.5).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
    }
}

// MARK: - Tira de miniaturas

private struct FilmStrip: View {
    @ObservedObject var model: ViewerModel
    let maxWidth: CGFloat

    static let height: CGFloat = FilmFrame.size(distance: 0).height + 2 * padding
    static let padding: CGFloat = 8
    private static let spacing: CGFloat = 6

    var body: some View {
        let entries = model.visibleEntries
        let currentIndex = model.currentIndex
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .bottom, spacing: Self.spacing) {
                    ForEach(Array(entries.enumerated()), id: \.element.url) { index, entry in
                        FilmFrame(entry: entry, distance: currentIndex.map { abs($0 - index) } ?? 9) {
                            model.select(entry)
                        }
                        .contextMenu {
                            Button("Abrir em nova janela") { model.openInNewWindow(entry.url) }
                            Button("Abrir em nova aba") { model.openInNewTab(entry.url) }
                            Divider()
                            Button("Mover para o Lixo") { model.moveToTrash(entry) }
                                .disabled(!model.canTrash)
                        }
                        .id(entry.url)
                    }
                }
                .padding(Self.padding)
            }
            .frame(width: max(min(contentWidth(count: entries.count), maxWidth), 80), height: Self.height)
            .onChange(of: model.current?.url, initial: true) { _, url in
                guard let url else { return }
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(url, anchor: .center) }
            }
        }
        .glass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Arquivos da pasta")
    }

    private func contentWidth(count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let near = min(count - 1, 2)
        let far = max(count - 1 - near, 0)
        return FilmFrame.size(distance: 0).width + CGFloat(near) * FilmFrame.size(distance: 1).width
            + CGFloat(far) * FilmFrame.size(distance: 2).width + CGFloat(count - 1) * Self.spacing + 2 * Self.padding
    }
}

private struct FilmFrame: View {
    let entry: MediaEntry
    let distance: Int
    let select: () -> Void
    @State private var thumbnail: ImagePreview?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func size(distance: Int) -> CGSize {
        switch distance {
        case 0: CGSize(width: 74, height: 50)
        case 1: CGSize(width: 62, height: 42)
        default: CGSize(width: 54, height: 37)
        }
    }

    var body: some View {
        let size = Self.size(distance: distance)
        let selected = distance == 0
        Button(action: select) {
            ZStack {
                Color.white.opacity(0.08)
                if let thumbnail {
                    Image(decorative: thumbnail.image, scale: 1).resizable().scaledToFill()
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .bottomTrailing) {
                if entry.kind != .image { KindBadge(kind: entry.kind, caption: nil).padding(3) }
            }
            .clipShape(RoundedRectangle(cornerRadius: selected ? 9 : 7, style: .continuous))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(.white.opacity(0.92), lineWidth: 1.5)
                        .padding(-3)
                }
            }
            .opacity(selected || hovered ? 1 : distance == 1 ? 0.88 : 0.68)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.2), value: distance)
        .animation(.easeOut(duration: 0.15), value: hovered)
        .help(entry.name)
        .accessibilityLabel(entry.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: entry) {
            let result = await ImageCache.shared.thumbnail(for: entry)
            if !Task.isCancelled { thumbnail = result }
        }
    }
}

// MARK: - Zoom

private struct ZoomReadout: View {
    @ObservedObject var reading: CameraReading
    let changeCamera: (CameraAction) -> Void

    var body: some View {
        Button {
            changeCamera(!reading.value.fits && reading.value.zoom == 1 ? .fit : .actual)
        } label: {
            Text(zoomPercentage(reading))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 32, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Alternar tamanho real e ajuste à janela (⌘1 / ⌘0)")
        .accessibilityLabel("Zoom \(zoomPercentage(reading))")
    }
}

private struct ZoomMenu: View {
    @ObservedObject var reading: CameraReading
    let changeCamera: (CameraAction) -> Void

    var body: some View {
        Menu {
            Button("Ajustar à janela") { changeCamera(.fit) }
            Button("Tamanho real") { changeCamera(.actual) }
            Divider()
            Button("Aumentar zoom") { changeCamera(.closer) }
            Button("Diminuir zoom") { changeCamera(.farther) }
        } label: {
            Text(zoomPercentage(reading))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .frame(width: 32, height: 28)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Zoom, \(zoomPercentage(reading))")
    }
}

@MainActor
private func zoomPercentage(_ reading: CameraReading) -> String {
    reading.value.zoom.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
}

// MARK: - Componentes

private struct PendingPhotoIndicator: View {
    @State private var visible = false

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .accessibilityLabel("Carregando imagem selecionada")
            .accessibilityHidden(!visible)
            .padding(10)
            .glass(in: Circle())
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled { visible = true }
            }
    }
}

/// Barra lateral: com um PDF aberto, abas para a pasta, as páginas e o sumário; nos outros arquivos, só a pasta.
private struct SidebarPanel: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var navigation: PDFNavigation

    var body: some View {
        VStack(spacing: 0) {
            if let contents = model.pdfContents {
                SidebarTabBar(model: model, hasOutline: !contents.outline.isEmpty)
                    .padding(.horizontal, 10)
                    .padding(.top, 9)
                    .padding(.bottom, model.sidebarTab == .files ? 0 : 4)
            }
            switch (model.sidebarTab, model.pdfContents) {
            case let (.pages, contents?):
                PDFPageList(navigation: navigation, contents: contents)
                    .id(contents.id)
            case let (.outline, contents?):
                PDFOutlineList(navigation: navigation, contents: contents)
                    .id(contents.id)
            default:
                FolderSidebar(model: model)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// "Pasta · Páginas · Sumário". O Sumário só aparece nos PDFs que têm um.
private struct SidebarTabBar: View {
    @ObservedObject var model: ViewerModel
    let hasOutline: Bool

    var body: some View {
        HStack(spacing: 2) {
            option(.files, shortcut: "⌥⌘S")
            option(.pages, shortcut: "⌥⌘2")
            if hasOutline { option(.outline, shortcut: "⌥⌘3") }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conteúdo da barra lateral")
    }

    private func option(_ tab: SidebarTab, shortcut: String) -> some View {
        let active = model.sidebarTab == tab
        return Button(tab.title) { model.chooseSidebarTab(tab) }
            .buttonStyle(QuietButton(active: active, inset: 9))
            .help(tab == .files ? tab.title : "\(tab.title) (\(shortcut))")
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct FolderSidebar: View {
    @ObservedObject var model: ViewerModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "folder")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
                    .accessibilityHidden(true)
                Text(model.folder?.lastPathComponent.nonEmpty ?? "/")
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.folder?.path ?? "/")
                Spacer(minLength: 2)
                Text(imageCount)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize()
                    .help("\(model.entries.count) arquivos na pasta")
            }
            .padding(.horizontal, 14)
            .frame(height: 40)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.55)).accessibilityHidden(true)
                TextField("Filtrar por nome", text: $model.filter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($searchFocused)
                    .onSubmit { searchFocused = false }
                if !model.filter.isEmpty {
                    Button { model.filter = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Limpar filtro")
                }
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Color.white.opacity(searchFocused ? 0.12 : 0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 10)
            .disabled(model.cropMode)
            .task(id: model.searchRequest) {
                guard model.searchRequest != nil else { return }
                searchFocused = true
                model.finishSearchRequest()
            }

            if model.availableKinds.count > 1 {
                KindFilterBar(model: model)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .disabled(model.cropMode)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.visibleEntries) { entry in
                            ThumbnailRow(entry: entry, selected: entry.url == model.current?.url) {
                                searchFocused = false
                                model.select(entry)
                            }
                            .contextMenu {
                                Button("Abrir em nova janela") { model.openInNewWindow(entry.url) }
                                Button("Abrir em nova aba") { model.openInNewTab(entry.url) }
                                Divider()
                                Button("Mover para o Lixo") { model.moveToTrash(entry) }
                                    .disabled(!model.canTrash)
                            }
                            .id(entry.url)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                }
                .defaultScrollAnchor(.top)
                .disabled(model.cropMode)
                .onChange(of: model.current?.url, initial: true) { _, url in
                    if let url { proxy.scrollTo(url) }
                }
            }
            .padding(.top, 4)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private var imageCount: String {
        let count = model.entries.count
        return model.filter.isEmpty && model.kindFilter == nil ? count.formatted() : "\(model.visibleEntries.count)/\(count)"
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

private struct ThumbnailRow: View {
    let entry: MediaEntry
    let selected: Bool
    let select: () -> Void
    @State private var thumbnail: ImagePreview?
    @State private var hovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                ZStack {
                    Color.white.opacity(0.08)
                    if let thumbnail {
                        Image(decorative: thumbnail.image, scale: 1).resizable().scaledToFill()
                    } else {
                        Image(systemName: entry.kind == .video ? "film" : entry.kind.symbol)
                            .font(.system(size: 12, weight: .light))
                            .foregroundStyle(secondary)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 44, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if entry.kind != .image { KindBadge(kind: entry.kind, caption: nil).padding(2) }
                }
                .accessibilityHidden(true)
                Text(entry.url.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.white.opacity(selected ? 1 : 0.82))
                Spacer(minLength: 0)
                if let caption = thumbnail?.caption {
                    Text(caption)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize()
                }
            }
            .padding(5)
            .contentShape(Rectangle())
            .background(Color.white.opacity(selected ? 0.16 : hovered ? 0.07 : 0),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(entry.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(entry.name)
        .task(id: entry) {
            let result = await ImageCache.shared.thumbnail(for: entry)
            if !Task.isCancelled { thumbnail = result }
        }
    }
}

private struct ToolIcon: View {
    let symbol: String
    let label: String
    var active = false
    let action: () -> Void

    init(_ symbol: String, label: String, active: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.active = active
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(RoundToolStyle(active: active))
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct RoundToolStyle: ButtonStyle {
    var active = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        HoverCircle(configuration: configuration, active: active, enabled: enabled)
    }

    private struct HoverCircle: View {
        let configuration: Configuration
        let active: Bool
        let enabled: Bool
        @State private var hover = false

        var body: some View {
            configuration.label
                .foregroundStyle(active && enabled ? accent : Color.white.opacity(enabled ? 0.92 : 0.3))
                .background(Circle().fill(Color.white.opacity(fill)))
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { hover = $0 }
        }

        private var fill: Double {
            guard enabled else { return 0 }
            if configuration.isPressed { return 0.2 }
            if active { return 0.14 }
            return hover ? 0.1 : 0
        }
    }
}

private struct QuietButton: ButtonStyle {
    var active = false
    var inset: CGFloat = 10
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        HoverButton(configuration: configuration, active: active, inset: inset, enabled: enabled)
    }

    private struct HoverButton: View {
        let configuration: Configuration
        let active: Bool
        let inset: CGFloat
        let enabled: Bool
        @State private var hover = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active && enabled ? Color.black.opacity(0.85) : Color.white.opacity(enabled ? 0.88 : 0.3))
                .padding(.horizontal, inset)
                .frame(minHeight: 28)
                .background(active && enabled ? Color.white.opacity(0.9)
                            : Color.white.opacity(configuration.isPressed ? 0.16 : hover && enabled ? 0.09 : 0),
                            in: Capsule())
                .contentShape(Capsule())
                .onHover { hover = $0 }
        }
    }
}

struct AccentButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(backdrop)
            .padding(.horizontal, 14)
            .frame(minHeight: 30)
            .background(accent.opacity(enabled ? (configuration.isPressed ? 0.83 : 1) : 0.5), in: Capsule())
            .contentShape(Capsule())
    }
}

private struct WindowDragSurface: NSViewRepresentable {
    let showsButtons: Bool

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) { nsView.showsButtons = showsButtons }

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        var showsButtons = true {
            didSet {
                if showsButtons != oldValue { updateButtons() }
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateButtons()
        }

        private func updateButtons() {
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window?.standardWindowButton(button)?.isHidden = !showsButtons
            }
        }
    }
}

// MARK: - Tipos de arquivo

/// Selo sobre a miniatura que identifica vídeos e PDFs.
private struct KindBadge: View {
    let kind: MediaKind
    let caption: String?

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: kind.symbol)
                .font(.system(size: 7, weight: .bold))
            if let caption {
                Text(caption).font(.system(size: 9, weight: .medium, design: .monospaced))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        .frame(minWidth: 14, minHeight: 14)
        .background(.black.opacity(0.62), in: Capsule())
        .accessibilityHidden(true)
    }
}

/// Filtro "Todos · Fotos · Vídeos · PDFs", exibido quando a pasta tem mais de um tipo.
private struct KindFilterBar: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        HStack(spacing: 2) {
            option("Todos", kind: nil)
            ForEach(model.availableKinds, id: \.self) { kind in
                option(kind.filterTitle, kind: kind)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filtrar por tipo")
    }

    private func option(_ title: String, kind: MediaKind?) -> some View {
        let active = model.kindFilter == kind
        return Button(title) { model.kindFilter = kind }
            .buttonStyle(QuietButton(active: active, inset: 8))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
