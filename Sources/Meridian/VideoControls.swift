import SwiftUI

/// Controles de reprodução exibidos acima da tira de miniaturas.
struct VideoControls: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        if let current = model.current, current.kind == .video, model.preview != nil {
            VideoControlBar(playback: model.video, url: current.url, saving: model.saving, saveFrame: model.saveVideoFrame)
        }
    }
}

/// Barra em vidro: reproduzir/pausar, tempo, linha do tempo arrastável, duração, salvar quadro, opções e mudo.
private struct VideoControlBar: View {
    @ObservedObject var playback: VideoPlayback
    let url: URL
    let saving: Bool
    let saveFrame: () -> Void

    var body: some View {
        if playback.url == url {
            // Em janelas muito estreitas, o botão da câmera dá lugar à linha do tempo; o comando continua nos menus.
            ViewThatFits(in: .horizontal) {
                controls(showsCamera: true)
                controls(showsCamera: false)
            }
            .padding(.horizontal, 6)
            .frame(height: 44)
            .videoGlass(in: Capsule())
            .frame(maxWidth: 520)
            // Deixa espaço para a coluna de ferramentas à direita em janelas estreitas.
            .padding(.horizontal, 62)
            .padding(.bottom, 8)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Controles do vídeo")
        }
    }

    private func controls(showsCamera: Bool) -> some View {
        HStack(spacing: 6) {
            VideoRoundButton(symbol: playback.isPlaying ? "pause.fill" : "play.fill",
                             label: playback.isPlaying ? "Pausar (Espaço)" : "Reproduzir (Espaço)",
                             action: playback.togglePlay)
                .disabled(playback.failed)
            VideoTimeline(playback: playback, clock: playback.clock)
            if showsCamera {
                VideoRoundButton(symbol: "camera", label: "Salvar quadro como imagem (⇧⌘S)", action: saveFrame)
                    .disabled(!playback.isLoaded || saving)
            }
            VideoOptionsMenu(playback: playback)
            VideoRoundButton(symbol: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             label: playback.isMuted ? "Ativar som (M)" : "Silenciar (M)",
                             active: playback.isMuted,
                             action: playback.toggleMute)
        }
    }
}

/// Menu com as opções de reprodução, para que novas opções não aumentem a barra.
/// Um ponto na cor de destaque aparece enquanto alguma opção estiver ativa.
private struct VideoOptionsMenu: View {
    @ObservedObject var playback: VideoPlayback

    var body: some View {
        Menu {
            Toggle(isOn: Binding(get: { playback.isLooping }, set: { _ in playback.toggleLoop() })) {
                Label("Repetir (R)", systemImage: "repeat")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .regular))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 32, height: 32)
        // O macOS desenha o rótulo do menu sempre na cor padrão; o ponto fica fora dele.
        .overlay(alignment: .topTrailing) {
            if playback.isLooping {
                Circle()
                    .fill(MeridianTheme.accent)
                    .frame(width: 6, height: 6)
                    .offset(x: -5, y: 6)
                    .allowsHitTesting(false)
            }
        }
        .help(playback.isLooping ? "Opções do vídeo (repetição ativada)" : "Opções do vídeo")
        .accessibilityLabel("Opções do vídeo")
        .accessibilityValue(playback.isLooping ? "Repetição ativada" : "")
    }
}

/// Tempo atual, linha do tempo e duração. É a única parte que acompanha o relógio da reprodução.
private struct VideoTimeline: View {
    @ObservedObject var playback: VideoPlayback
    @ObservedObject var clock: VideoClock

    private var progress: Double {
        playback.duration > 0 ? min(max(clock.time / playback.duration, 0), 1) : 0
    }

    var body: some View {
        HStack(spacing: 9) {
            Text(VideoMedia.timeText(clock.time))
                .frame(minWidth: 30, alignment: .trailing)
                .accessibilityHidden(true)
            VideoScrubber(progress: progress, enabled: playback.isLoaded,
                          onBegin: playback.beginScrub, onChange: playback.scrub(to:), onEnd: playback.endScrub)
                .frame(minWidth: 40, maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel("Posição da reprodução")
                .accessibilityValue("\(VideoMedia.spokenTime(clock.time)) de \(VideoMedia.spokenTime(playback.duration))")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: playback.skip(by: 5)
                    case .decrement: playback.skip(by: -5)
                    @unknown default: break
                    }
                }
            Text(VideoMedia.timeText(playback.duration))
                .frame(minWidth: 30, alignment: .leading)
                .accessibilityHidden(true)
        }
        .font(.system(size: 11, design: .monospaced))
        .monospacedDigit()
        .foregroundStyle(.white.opacity(0.72))
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }
}

/// Trilho fino com indicador; clicar ou arrastar posiciona o vídeo.
private struct VideoScrubber: View {
    let progress: Double
    let enabled: Bool
    let onBegin: () -> Void
    let onChange: (Double) -> Void
    let onEnd: () -> Void
    @State private var dragging = false
    @State private var hover = false

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let knob: CGFloat = dragging || hover ? 12 : 8
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2)).frame(height: 4)
                Capsule().fill(MeridianTheme.accent).frame(width: max(4, width * progress), height: 4)
                Circle()
                    .fill(MeridianTheme.accent)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .offset(x: min(max(width * progress - knob / 2, 0), width - knob))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.12), value: knob)
            .onHover { hover = $0 && enabled }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard enabled else { return }
                        if !dragging {
                            dragging = true
                            onBegin()
                        }
                        onChange(Double(value.location.x / width))
                    }
                    .onEnded { value in
                        guard dragging else { return }
                        onChange(Double(value.location.x / width))
                        dragging = false
                        onEnd()
                    }
            )
        }
        .frame(height: 24)
    }
}

/// Botão redondo no estilo das ferramentas flutuantes do visualizador.
private struct VideoRoundButton: View {
    let symbol: String
    let label: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .regular))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(VideoRoundButtonStyle(active: active))
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct VideoRoundButtonStyle: ButtonStyle {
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
                .foregroundStyle(active && enabled ? MeridianTheme.accent : Color.white.opacity(enabled ? 0.92 : 0.3))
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

extension View {
    /// Mesmo vidro dos controles flutuantes do `ViewerView` (que mantém o seu como `fileprivate`).
    @ViewBuilder
    func videoGlass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            videoMaterialGlass(in: shape)
        }
        #else
        videoMaterialGlass(in: shape)
        #endif
    }

    private func videoMaterialGlass<S: Shape>(in shape: S) -> some View {
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.stroke(Color.white.opacity(0.16), lineWidth: 0.5).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
    }
}
