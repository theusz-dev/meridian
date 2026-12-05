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

    var body: some View {
        VStack(spacing: 0) {
            titleStrip
            line
            toolbar
            line
            HStack(spacing: 0) {
                if model.sidebarVisible {
                    FolderSidebar(model: model)
                        .frame(width: 244)
                        .background(sidebar)
                    Rectangle().fill(divider).frame(width: 1)
                }
                VStack(spacing: 0) {
                    workspace
                    if model.cropMode { cropBar }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            line
            statusBar
        }
        .background(chrome)
        .preferredColorScheme(.dark)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: model.handleDrop)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 11).strokeBorder(accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(9)
                    .allowsHitTesting(false)
            }
        }
    }

    private var titleStrip: some View {
        HStack(spacing: 7) {
            Image(systemName: "aperture")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            Text("Lume")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.91))
            Spacer()
        }
        .padding(.leading, 87)
        .frame(height: 34)
        .background(Color(hex: 0x202126))
        .background(WindowDragSurface())
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 9) {
                ToolIcon("sidebar.left", label: model.sidebarVisible ? "Ocultar barra lateral" : "Mostrar barra lateral",
                         active: model.sidebarVisible) { model.sidebarVisible.toggle() }
                Button(action: model.chooseFolder) {
                    Label("Abrir pasta", systemImage: "folder")
                }
                .buttonStyle(QuietButton())
                .help("Abrir pasta (⇧⌘O)")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: model.sidebarVisible ? 244 : 164)

            HStack(spacing: 3) {
                ToolIcon("chevron.left", label: "Imagem anterior (←)") { model.move(-1) }
                    .disabled(!model.canGoBack)
                ToolIcon("chevron.right", label: "Próxima imagem (→)") { model.move(1) }
                    .disabled(!model.canGoForward)
            }
            .padding(.leading, 10)

            Spacer(minLength: 12)
            VStack(spacing: 2) {
                if let current = model.current {
                    Text(current.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                    if let index = model.currentIndex {
                        Text("\(index + 1) de \(model.visibleEntries.count)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(muted)
                    }
                }
            }
            .frame(maxWidth: 420)
            Spacer(minLength: 12)

            HStack(spacing: 5) {
                ToolIcon("rotate.left", label: "Girar à esquerda (⌘L)") { model.rotate(-1) }
                    .disabled(model.preview == nil || model.saving)
                Button {
                    if model.cropMode { model.stopCrop() } else { model.startCrop() }
                } label: {
                    Label("Recortar", systemImage: "crop")
                }
                .buttonStyle(QuietButton(active: model.cropMode))
                .disabled(model.preview == nil || model.saving)
                .help("Recortar (⌘K)")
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
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium))
                        .frame(width: 26, height: 27)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Mais ações")
            }
            .padding(.trailing, 15)
        }
        .frame(height: 52)
    }

    private var workspace: some View {
        ZStack {
            Rectangle()
                .fill(RadialGradient(colors: [Color(hex: 0x1C1D23), Color(hex: 0x121317)],
                                     center: .center, startRadius: 20, endRadius: 600))
            if let entry = model.current, let preview = model.preview {
                ImageCanvas(model: model, entry: entry, preview: preview)
                    .accessibilityLabel(entry.name)
            } else if model.opening || (model.current != nil && !model.previewFailed) {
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
            if model.opening && model.preview != nil {
                ProgressView().controlSize(.small).padding(12)
                    .background(chrome, in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(12)
            }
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
            line
            HStack(spacing: 10) {
                Label("Proporção", systemImage: "aspectratio")
                    .foregroundStyle(muted)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.trailing, 1)
                HStack(spacing: 2) {
                    ForEach(CropRatio.allCases) { ratio in
                        Button(ratio.rawValue) { model.setRatio(ratio) }
                            .buttonStyle(QuietButton(active: model.cropRatio == ratio))
                            .accessibilityAddTraits(model.cropRatio == ratio ? .isSelected : [])
                    }
                }
                Spacer(minLength: 4)
                Text("\(Int(crop.width)) × \(Int(crop.height)) px")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(muted)
                ToolIcon("arrow.counterclockwise", label: "Redefinir recorte") { model.resetCrop() }
                Button("Cancelar", action: model.stopCrop)
                    .buttonStyle(QuietButton())
                    .help("Cancelar recorte (Esc)")
                Button(action: model.saveCopy) {
                    Label(model.saving ? "Salvando…" : "Salvar cópia", systemImage: "checkmark")
                }
                .buttonStyle(AccentButton())
                .disabled(model.saving || crop.isEmpty)
            }
            .padding(.horizontal, 13)
            .frame(minHeight: 53)
            .background(chrome)
        }
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if let preview = model.preview {
                Label("\(Int(model.orientedSize.width)) × \(Int(model.orientedSize.height)) px", systemImage: "photo")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                Text(preview.format)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                if let bytes = model.current?.bytes {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
            } else {
                Text(model.folder == nil ? "Nenhuma pasta aberta" : "\(model.entries.count) \(model.entries.count == 1 ? "imagem" : "imagens")")
                    .font(.system(size: 11))
            }
            Spacer()
            if let notice = model.notice {
                Label(notice, systemImage: "checkmark.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accent)
            }
            Spacer()
            HStack(spacing: 4) {
                Button("Ajustar") { model.changeCamera(.fit) }
                    .buttonStyle(QuietButton(active: model.isFit))
                    .help("Ajustar à janela (⌘0)")
                Button("100%") { model.changeCamera(.actual) }
                    .buttonStyle(QuietButton(active: !model.isFit && model.zoom == 1))
                    .help("Tamanho real (⌘1)")
                Rectangle().fill(divider).frame(width: 1, height: 14).padding(.horizontal, 3)
                ToolIcon("minus", label: "Diminuir zoom (⌘−)", width: 25) { model.changeCamera(.farther) }
                Text(model.zoom.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(minWidth: 42)
                    .accessibilityLabel("Zoom \(model.zoom.map { "\(Int(($0 * 100).rounded())) por cento" } ?? "indisponível")")
                ToolIcon("plus", label: "Aumentar zoom (⌘+)", width: 25) { model.changeCamera(.closer) }
            }
            .disabled(model.preview == nil)
        }
        .foregroundStyle(muted)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 37)
    }

    private var line: some View { Rectangle().fill(divider).frame(height: 1) }
}

private struct FolderSidebar: View {
    @ObservedObject var model: ViewerModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(accent)
                    .frame(width: 32, height: 32)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.folder?.lastPathComponent.nonEmpty ?? (model.folder == nil ? "Biblioteca" : "/"))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(model.folder?.path ?? "Biblioteca")
                    Text(model.folder == nil ? "Aguardando uma pasta" : imageCount)
                        .font(.system(size: 11))
                        .foregroundStyle(muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13)
            .padding(.top, 14)
            .padding(.bottom, 13)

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
            .padding(.horizontal, 9)
            .frame(height: 29)
            .background(Color.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(searchFocused ? accent.opacity(0.63) : divider) }
            .padding(.horizontal, 13)
            .disabled(model.folder == nil || model.cropMode)
            .onChange(of: model.searchRequest) { _, _ in searchFocused = true }

            if model.folder != nil {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(model.visibleEntries) { entry in
                                ThumbnailRow(entry: entry, selected: entry.url == model.current?.url) {
                                    searchFocused = false
                                    model.select(entry)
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
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private var imageCount: String {
        let count = model.entries.count
        let countLabel = "\(count) \(count == 1 ? "imagem" : "imagens")"
        return model.filter.isEmpty ? countLabel : "\(model.visibleEntries.count) de \(countLabel)"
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
            HStack(spacing: 9) {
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
                .frame(width: 47, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.url.deletingPathExtension().lastPathComponent)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(selected ? accent : .white.opacity(0.88))
                    if let thumbnail {
                        Text("\(thumbnail.format)  ·  \(Int(thumbnail.pixels.width)) × \(Int(thumbnail.pixels.height))")
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                            .foregroundStyle(muted)
                    }
                }
                Spacer(minLength: 0)
                if selected {
                    Circle().fill(accent).frame(width: 4, height: 4).padding(.trailing, 2)
                }
            }
            .padding(.horizontal, 7)
            .frame(height: 46)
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
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
}
