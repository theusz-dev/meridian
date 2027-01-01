import AVFoundation
import AppKit

/// Tempo atual da reprodução, separado de `VideoPlayback` para que só a linha do tempo
/// se redesenhe a cada atualização (cerca de 8 vezes por segundo).
@MainActor
final class VideoClock: ObservableObject {
    @Published fileprivate(set) var time: Double = 0
}

/// Estado da reprodução compartilhado entre `VideoStage` e `VideoControls`.
/// Há um por janela; cada vídeo aberto substitui o player anterior.
@MainActor
final class VideoPlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    /// Arquivo carregado no player.
    @Published private(set) var url: URL?
    /// Reproduzindo ou esperando dados para reproduzir.
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var failed = false
    /// Mudo e volume valem para a janela inteira e passam de um vídeo para o próximo.
    @Published private(set) var isMuted = false
    @Published private(set) var volume: Float = 1
    /// Recomeça do início ao terminar. Vale para a janela inteira, como o mudo.
    @Published private(set) var isLooping = false
    let clock = VideoClock()

    var isLoaded: Bool { player != nil && !failed && duration > 0 }

    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var scrubbing = false
    private var resumeAfterScrub = false
    private var seeking = false
    private var pendingSeek: Double?

    private static let interval = CMTime(value: 1, timescale: 8)
    private static let skip: Double = 5

    // MARK: Ciclo de vida

    /// Carrega o arquivo e começa a reproduzir. Não faz nada se ele já estiver carregado.
    func open(_ url: URL) {
        guard self.url != url || player == nil else { return }
        close()
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        player.isMuted = isMuted
        player.volume = volume
        self.url = url
        self.player = player
        observe(player, item: item)
        player.play()
        isPlaying = true
    }

    /// Para e libera o player. Com `url`, só fecha se for esse o arquivo carregado.
    func close(_ url: URL? = nil) {
        if let url, url != self.url { return }
        if let player {
            if let timeObserver { player.removeTimeObserver(timeObserver) }
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        observations.forEach { $0.invalidate() }
        observations = []
        timeObserver = nil
        endObserver = nil
        player = nil
        self.url = nil
        isPlaying = false
        duration = 0
        failed = false
        scrubbing = false
        seeking = false
        pendingSeek = nil
        clock.time = 0
    }

    private func observe(_ player: AVPlayer, item: AVPlayerItem) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: Self.interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time, from: player) }
        }
        observations = [
            item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                let status = item.status
                let duration = item.duration
                Task { @MainActor in self?.itemChanged(status: status, duration: duration, of: player) }
            },
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
                let status = player.timeControlStatus
                Task { @MainActor in self?.controlChanged(status, of: player) }
            },
        ]
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                             object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reachedEnd(of: player) }
        }
    }

    private func tick(_ time: CMTime, from player: AVPlayer) {
        guard player === self.player, !scrubbing, !seeking, time.isNumeric else { return }
        setTime(time.seconds)
    }

    private func itemChanged(status: AVPlayerItem.Status, duration: CMTime, of player: AVPlayer) {
        guard player === self.player else { return }
        switch status {
        case .readyToPlay:
            if duration.isNumeric, duration.seconds > 0 { self.duration = duration.seconds }
        case .failed:
            failed = true
            isPlaying = false
            player.pause()
        default:
            break
        }
    }

    private func controlChanged(_ status: AVPlayer.TimeControlStatus, of player: AVPlayer) {
        guard player === self.player, !scrubbing else { return }
        let playing = status != .paused
        if isPlaying != playing { isPlaying = playing }
    }

    private func reachedEnd(of player: AVPlayer) {
        guard player === self.player else { return }
        if isLooping && !scrubbing {
            setTime(0)
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
            isPlaying = true
            return
        }
        isPlaying = false
        setTime(duration)
    }

    private func setTime(_ seconds: Double) {
        let clamped = duration > 0 ? min(max(seconds, 0), duration) : max(seconds, 0)
        if abs(clock.time - clamped) > 0.001 { clock.time = clamped }
    }

    /// Momento do quadro na tela ou, durante uma busca, do quadro que está para aparecer.
    var frameTime: CMTime {
        guard let player, !seeking else { return CMTime(seconds: clock.time, preferredTimescale: 600) }
        return player.currentTime()
    }

    // MARK: Ações

    func togglePlay() {
        guard let player, !failed else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0 && clock.time >= duration - 0.05 { seek(to: 0) }
            player.play()
            isPlaying = true
        }
    }

    func skip(by delta: Double) {
        guard isLoaded else { return }
        seek(to: clock.time + delta)
    }

    func toggleMute() {
        isMuted.toggle()
        player?.isMuted = isMuted
    }

    func toggleLoop() {
        isLooping.toggle()
    }

    func setVolume(_ value: Float) {
        volume = min(max(value, 0), 1)
        player?.volume = volume
        if volume > 0 && isMuted { toggleMute() }
    }

    /// Posiciona com precisão de quadro. Pedidos feitos durante uma busca em andamento
    /// substituem uns aos outros, e só o último é atendido quando ela termina.
    func seek(to seconds: Double) {
        guard isLoaded else { return }
        let target = min(max(seconds, 0), duration)
        setTime(target)
        if seeking {
            pendingSeek = target
        } else {
            performSeek(target)
        }
    }

    private func performSeek(_ target: Double) {
        guard let player else { return }
        seeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero,
                    toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.seekFinished(on: player) }
        }
    }

    private func seekFinished(on player: AVPlayer) {
        guard player === self.player else { return }
        if let next = pendingSeek {
            pendingSeek = nil
            performSeek(next)
        } else {
            seeking = false
        }
    }

    // MARK: Arraste na linha do tempo

    func beginScrub() {
        guard isLoaded, let player, !scrubbing else { return }
        scrubbing = true
        resumeAfterScrub = isPlaying
        player.pause()
    }

    func scrub(to fraction: Double) {
        guard isLoaded else { return }
        seek(to: min(max(fraction, 0), 1) * duration)
    }

    func endScrub() {
        guard scrubbing, let player else { return }
        scrubbing = false
        if resumeAfterScrub && clock.time < duration - 0.05 {
            player.play()
            isPlaying = true
        } else {
            isPlaying = false
        }
    }

    // MARK: Teclado

    /// Registra os atalhos de vídeo no modelo da janela.
    func installKeys(on model: ViewerModel) {
        model.mediaKeyHandler = { [weak model] event in
            guard let model, let current = model.current, current.kind == .video else { return false }
            return model.video.handleKey(event, for: current.url)
        }
    }

    /// Remove os atalhos, a menos que outro visualizador já tenha registrado os seus.
    /// Vídeos compartilham o mesmo tratador, e PDFs registram o próprio ao aparecer.
    func removeKeys(from model: ViewerModel) {
        if model.current.map({ $0.kind == .image }) ?? true { model.mediaKeyHandler = nil }
    }

    /// Espaço reproduz ou pausa, ⇧← e ⇧→ voltam ou avançam 5 s, M liga ou desliga o som
    /// e R liga ou desliga a repetição.
    /// ← e → sem modificadores continuam navegando entre os arquivos da pasta.
    func handleKey(_ event: NSEvent, for url: URL) -> Bool {
        guard url == self.url, player != nil, !failed else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.keyCode, modifiers) {
        case (49, []):
            if !event.isARepeat { togglePlay() }
            return true
        case (123, .shift):
            skip(by: -Self.skip)
            return true
        case (124, .shift):
            skip(by: Self.skip)
            return true
        case (_, []) where event.charactersIgnoringModifiers?.lowercased() == "m":
            if !event.isARepeat { toggleMute() }
            return true
        case (_, []) where event.charactersIgnoringModifiers?.lowercased() == "r":
            if !event.isARepeat { toggleLoop() }
            return true
        default:
            return false
        }
    }
}
