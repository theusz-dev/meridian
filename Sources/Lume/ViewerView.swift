import SwiftUI
import UniformTypeIdentifiers

private let chrome = Color(hex: 0x1B1C20)
private let sidebar = Color(hex: 0x1D1E22)
private let divider = Color.white.opacity(0.08)
private let muted = Color(hex: 0xADABB4)
private let secondary = Color(hex: 0x918F9B)
private let accent = Color(hex: 0xFFCB8C)

extension Color {
    fileprivate init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}

struct ViewerView: View {
    @ObservedObject var model: ViewerModel
    @State private var dropTargeted = false
    @State private var hoveringToolbar = false
    @State private var showingInfo = false

    private let toolbarHeight: CGFloat = 39
    private let sidebarWidth: CGFloat = 182
    private let cropBarHeight: CGFloat = 40

    private var showsSidebar: Bool { model.folder != nil && model.sidebarVisible && !model.isPhotoOnly }
    private var showsToolbar: Bool { !model.isPhotoOnly || hoveringToolbar || showingInfo }

    private var viewportInsets: NSEdgeInsets {
        NSEdgeInsets(top: model.isPhotoOnly ? 0 : toolbarHeight, left: showsSidebar ? sidebarWidth : 0,
                     bottom: model.cropMode ? cropBarHeight : 0, right: 0)
    }

    var body: some View {
        ZStack(alignment: .top) {
            workspace
            if showsSidebar {
                FolderSidebar(model: model)
                    .frame(width: sidebarWidth)
                    .background(sidebar)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(divider).frame(width: 1).allowsHitTesting(false)
                    }
                    .padding(.top, toolbarHeight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if model.cropMode {
                cropBar
                    .padding(.leading, viewportInsets.left)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            toolbarSurface
            if let notice = model.notice {
                Label(notice, systemImage: "checkmark.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(chrome, in: Capsule())
                    .padding(13)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .allowsHitTesting(false)
            }
        }
        .background(chrome)
        .preferredColorScheme(.dark)
        .onChange(of: model.current?.url) { _, _ in showingInfo = false }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: model.handleDrop)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 11).strokeBorder(accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(9)
                    .allowsHitTesting(false)
            }
        }
    }

    private var toolbarSurface: some View {
        ZStack {
            if showsToolbar {
                toolbar
            } else {
                Color.clear
            }
        }
        .frame(height: toolbarHeight)
        .contentShape(Rectangle())
        .onHover { hoveringToolbar = $0 }
        .background(WindowDragSurface(showsButtons: showsToolbar).allowsHitTesting(showsToolbar))
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            ToolIcon("folder", label: "Abrir pasta (⇧⌘O)", width: 28, action: model.chooseFolder)
            if model.folder != nil {
                ToolIcon("sidebar.left", label: showsSidebar ? "Ocultar barra lateral" : "Mostrar barra lateral",
                         active: showsSidebar, width: 28, action: model.toggleSidebar)
            }
            if model.current != nil {
                toolSeparator
                ToolIcon("chevron.left", label: "Imagem anterior (←)", width: 25) { model.move(-1) }
                    .disabled(!model.canGoBack)
                ToolIcon("chevron.right", label: "Próxima imagem (→)", width: 25) { model.move(1) }
                    .disabled(!model.canGoForward)
            }

            imageTitle
                .padding(.horizontal, 7)

            Spacer(minLength: 5)
            if model.preview != nil {
                zoomControls
                toolSeparator
                ToolIcon("rotate.left", label: "Girar à esquerda (⌘L)", width: 28) { model.rotate(-1) }
                    .disabled(model.saving)
                Button {
                    if model.cropMode { model.stopCrop() } else { model.startCrop() }
                } label: {
                    Label("Recortar", systemImage: "crop")
                }
                .buttonStyle(QuietButton(active: model.cropMode))
                .disabled(model.saving)
                .help("Recortar (⌘K)")
                ToolIcon("info.circle", label: "Informações da imagem", active: showingInfo, width: 28) {
                    showingInfo.toggle()
                }
                .popover(isPresented: $showingInfo) { imageInfo }
            }

            Menu {
                Button("Abrir imagem…", action: model.chooseImage)
                Button("Atualizar pasta", action: model.refresh)
                    .disabled(model.folder == nil)
                Divider()
                Button("Girar à direita") { model.rotate(1) }
                    .disabled(model.preview == nil || model.saving)
                Button("Salvar cópia…", action: model.saveCopy)
                    .disabled(model.preview == nil || model.saving)
                Button("Mostrar no Finder", action: model.reveal)
                    .disabled(model.folder == nil)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium))
                    .frame(width: 24, height: 26)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Mais ações")
        }
        .padding(.leading, 81)
        .padding(.trailing, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(chrome)
        .overlay(alignment: .bottom) { line.allowsHitTesting(false) }
    }

    private var imageTitle: some View {
        HStack(spacing: 8) {
            if let current = model.current {
                Text(current.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(current.name)
                    .accessibilityAddTraits(.isHeader)
                if let index = model.currentIndex {
                    Text("\(index + 1)/\(model.visibleEntries.count)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(muted)
                        .fixedSize()
                        .accessibilityLabel("Imagem \(index + 1) de \(model.visibleEntries.count)")
                }
            } else {
                Text(model.folder?.lastPathComponent.nonEmpty ?? "Lume")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(muted)
                    .lineLimit(1)
            }
        }
    }

    private var zoomControls: some View {
        HStack(spacing: 0) {
            ToolIcon("arrow.up.left.and.arrow.down.right", label: "Ajustar à janela (⌘0)", active: model.isFit, width: 27) {
                model.changeCamera(.fit)
            }
            ToolIcon("minus", label: "Diminuir zoom (⌘−)", width: 25) { model.changeCamera(.farther) }
            Button {
                model.changeCamera(!model.isFit && model.zoom == 1 ? .fit : .actual)
            } label: {
                Text(model.zoom.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .monospacedDigit()
                    .frame(minWidth: 32)
            }
            .buttonStyle(QuietButton(inset: 3))
            .help("Alternar tamanho real e ajuste à janela (⌘1 / ⌘0)")
            ToolIcon("plus", label: "Aumentar zoom (⌘+)", width: 25) { model.changeCamera(.closer) }
        }
        .fixedSize()
    }

    private var imageInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let preview = model.preview, let current = model.current {
                Text(current.name)
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                LabeledContent("Dimensões", value: "\(Int(model.orientedSize.width)) × \(Int(model.orientedSize.height)) px")
                LabeledContent("Formato", value: preview.format)
                if let bytes = current.bytes {
                    LabeledContent("Tamanho", value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                }
            }
        }
        .font(.system(size: 12))
        .frame(width: 240)
        .padding(13)
    }

    private var workspace: some View {
        let insets = viewportInsets
        return ZStack {
            Rectangle()
                .fill(RadialGradient(colors: [Color(hex: 0x1C1D23), Color(hex: 0x121317)],
                                     center: .center, startRadius: 20, endRadius: 600))
            if let entry = model.current, let preview = model.preview {
                ImageCanvas(model: model, entry: entry, preview: preview, insets: insets)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(entry.name)
            } else {
                placeholder
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, insets.top)
                    .padding(.leading, insets.left)
            }
            if model.opening && model.preview != nil {
                ProgressView().controlSize(.small).padding(10)
                    .background(chrome, in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.trailing, 10)
                    .padding(.top, toolbarHeight + 9)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        if model.opening || (model.current != nil && !model.previewFailed) {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Carregando imagem")
        } else if model.previewFailed {
            message(icon: "exclamationmark.triangle", title: "Imagem indisponível",
                    detail: "Não foi possível ler o arquivo selecionado.")
        } else if model.folder == nil {
            welcome
        } else if model.entries.isEmpty {
            message(icon: "photo.on.rectangle", title: "Nenhuma imagem na pasta",
                    detail: "Nenhuma imagem compatível foi encontrada.", action: model.chooseFolder)
        } else {
            message(icon: "magnifyingglass", title: "Nenhuma imagem encontrada",
                    detail: "Experimente outro nome ou extensão.")
        }
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            WelcomeArtwork()
                .frame(width: 224, height: 153)
                .accessibilityHidden(true)
                .padding(.bottom, 23)
            Text("Abra uma pasta de imagens")
                .font(.system(size: 26, weight: .semibold))
                .tracking(-0.65)
                .accessibilityAddTraits(.isHeader)
            Text("Arraste uma pasta ou uma imagem para começar.")
                .font(.system(size: 13))
                .foregroundStyle(muted)
                .padding(.top, 8)
            Button(action: model.chooseFolder) {
                Label("Escolher pasta", systemImage: "folder")
                    .padding(.horizontal, 3)
            }
            .buttonStyle(AccentButton())
            .padding(.top, 22)
            Button("Abrir uma imagem…", action: model.chooseImage)
                .buttonStyle(.plain)
                .foregroundStyle(muted)
                .font(.system(size: 12, weight: .medium))
                .padding(.top, 13)
        }
        .padding(24)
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

    private var cropBar: some View {
        let crop = model.cropPixels
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "aspectratio")
                    .foregroundStyle(muted)
                    .font(.system(size: 12, weight: .medium))
                    .help("Proporção do recorte")
                    .accessibilityLabel("Proporção do recorte")
                HStack(spacing: 2) {
                    ForEach(CropRatio.allCases) { ratio in
                        Button(ratio.rawValue) { model.setRatio(ratio) }
                            .buttonStyle(QuietButton(active: model.cropRatio == ratio, inset: 6))
                            .accessibilityAddTraits(model.cropRatio == ratio ? .isSelected : [])
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                Text("\(Int(crop.width)) × \(Int(crop.height)) px")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(muted)
                    .lineLimit(1)
                ToolIcon("arrow.counterclockwise", label: "Redefinir recorte", width: 27) { model.resetCrop() }
                Button("Cancelar", action: model.stopCrop)
                    .buttonStyle(QuietButton(inset: 6))
                    .fixedSize()
                    .help("Cancelar recorte (Esc)")
                Button(action: model.saveCopy) {
                    Label(model.saving ? "Salvando…" : "Salvar cópia", systemImage: "checkmark")
                }
                .buttonStyle(AccentButton())
                .fixedSize()
                .disabled(model.saving || crop.isEmpty)
            }
            .padding(.horizontal, 10)
            .frame(height: cropBarHeight)
            .background(chrome)
            .overlay(alignment: .top) { line.allowsHitTesting(false) }
        }
    }

    private var toolSeparator: some View {
        Rectangle().fill(divider).frame(width: 1, height: 14).padding(.horizontal, 2)
    }

    private var line: some View { Rectangle().fill(divider).frame(height: 1) }
}

private struct FolderSidebar: View {
    @ObservedObject var model: ViewerModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(muted)
                    .accessibilityHidden(true)
                Text(model.folder?.lastPathComponent.nonEmpty ?? "/")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.folder?.path ?? "/")
                Spacer(minLength: 2)
                Text(imageCount)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(muted)
                    .fixedSize()
                    .help("\(model.entries.count) imagens na pasta")
            }
            .padding(.horizontal, 10)
            .frame(height: 31)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(secondary).accessibilityHidden(true)
                TextField("Filtrar por nome", text: $model.filter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($searchFocused)
                    .onSubmit { searchFocused = false }
                if !model.filter.isEmpty {
                    ToolIcon("xmark.circle.fill", label: "Limpar filtro", width: 19) { model.filter = "" }
                }
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 7)
            .frame(height: 25)
            .background(Color.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(searchFocused ? accent.opacity(0.63) : divider) }
            .padding(.horizontal, 8)
            .disabled(model.cropMode)
            .task(id: model.searchRequest) {
                guard model.searchRequest != nil else { return }
                searchFocused = true
                model.finishSearchRequest()
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.visibleEntries) { entry in
                            ThumbnailRow(entry: entry, selected: entry.url == model.current?.url) {
                                searchFocused = false
                                model.select(entry)
                            }
                            .id(entry.url)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
                .defaultScrollAnchor(.top)
                .disabled(model.cropMode)
                .onChange(of: model.current?.url, initial: true) { _, url in
                    if let url { proxy.scrollTo(url) }
                }
            }
            .padding(.top, 3)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private var imageCount: String {
        let count = model.entries.count
        return model.filter.isEmpty ? count.formatted() : "\(model.visibleEntries.count)/\(count)"
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

private struct ThumbnailRow: View {
    let entry: ImageEntry
    let selected: Bool
    let select: () -> Void
    @State private var thumbnail: ImagePreview?
    @State private var hovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 7) {
                ZStack {
                    Color(hex: 0x15161A)
                    if let thumbnail {
                        Image(decorative: thumbnail.image, scale: 1).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 13, weight: .light))
                            .foregroundStyle(secondary)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 37, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true)
                Text(entry.url.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 12, weight: selected ? .medium : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(selected ? accent : .white.opacity(0.88))
                Spacer(minLength: 0)
                if selected {
                    Circle().fill(accent).frame(width: 4, height: 4).padding(.trailing, 2)
                }
            }
            .padding(.horizontal, 5)
            .frame(height: 34)
            .contentShape(Rectangle())
            .background(selected ? accent.opacity(0.11) : Color.white.opacity(hovered ? 0.054 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(accent.opacity(0.24))
                }
            }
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
    var width: CGFloat = 31
    let action: () -> Void

    init(_ symbol: String, label: String, active: Bool = false, width: CGFloat = 31, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.active = active
        self.width = width
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: width, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietButton(active: active, inset: 0))
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct QuietButton: ButtonStyle {
    var active = false
    var inset: CGFloat = 9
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
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active && enabled ? accent : Color.white.opacity(enabled ? 0.85 : 0.28))
                .padding(.horizontal, inset)
                .frame(minHeight: 26)
                .background(active && enabled ? accent.opacity(0.12)
                            : Color.white.opacity(configuration.isPressed ? 0.13 : hover && enabled ? 0.075 : 0),
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .onHover { hover = $0 }
        }
    }
}

private struct AccentButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color(hex: 0x251A12))
            .padding(.horizontal, 13)
            .frame(minHeight: 31)
            .background(accent.opacity(enabled ? (configuration.isPressed ? 0.83 : 1) : 0.5),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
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
