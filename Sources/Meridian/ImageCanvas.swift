import AppKit
import QuartzCore
import SwiftUI

struct ImageCanvas: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: ViewerModel
    let entry: MediaEntry
    let preview: ImagePreview
    let insets: NSEdgeInsets
    var isCurrent = true

    func makeNSView(context: Context) -> RasterView { RasterView() }

    func updateNSView(_ view: RasterView, context: Context) {
        view.onCrop = { [weak model] rect in model?.updateCrop(rect) }
        view.onCamera = { [weak model] zoom, fits, fillsWindow, desiredPixels, entry in
            model?.cameraChanged(zoom: zoom, fits: fits, fillsWindow: fillsWindow, desiredPixels: desiredPixels, entry: entry)
        }
        view.update(entry: entry.url, preview: preview, turns: model.turns,
                    crop: model.cropMode ? model.cropRect : nil, ratio: model.normalizedCropRatio,
                    command: model.camera, insets: insets, isCurrent: isCurrent, reduceMotion: reduceMotion)
    }
}

final class RasterView: NSView {
    var onCrop: ((CGRect) -> Void)?
    var onCamera: ((CGFloat, Bool, Bool, Int, URL) -> Void)?

    private enum Drag {
        case pan
        case moveCrop(CGRect, CGPoint)
        case resize(CGPoint, CGPoint, CGPoint)
        case startCrop(CGPoint)
    }

    private struct LayerGeometry: Equatable {
        let viewport: CGRect
        let image: CGRect
        let backing: CGFloat
        let turns: Int
        let crop: CGRect?
        let pixelated: Bool
        let castsShadow: Bool
    }

    private struct CameraReport: Equatable {
        let entry: URL
        let zoom: CGFloat
        let fits: Bool
        let fillsWindow: Bool
        let desiredPixels: Int
    }

    private let viewportLayer = CALayer()
    private let photoLayer = CALayer()
    private let cropShade = CAShapeLayer()
    private let cropOutline = CAShapeLayer()
    private let cropGrid = CAShapeLayer()
    private let cropHandles = CAShapeLayer()
    private var layerGeometry: LayerGeometry?

    private var entry: URL?
    private var preview: ImagePreview?
    private var turns = 0
    private var crop: CGRect?
    private var ratio: CGFloat?
    private var commandID: UUID?
    private var cropDrag: Drag?
    private var dragStart: CGPoint?
    private var cameraScale: CGFloat?
    private var offset = CGPoint.zero
    private var insets = NSEdgeInsets()
    private var cameraReportPending = false
    private var lastCameraReport: CameraReport?
    private var isCurrent = true
    private let photoTransitionKey = "transition"
    private var reduceMotion = false
    private var animationPlayer: AnimatedImagePlayer?
    /// Verdadeiro quando `photoLayer` mostra um quadro da animação em vez de `preview.image`.
    private var showsAnimationFrame = false
    /// Tamanho máximo dos quadros animados decodificados, para GIFs grandes não pesarem na memória.
    private static let animationFrameLimit = 2048

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(viewportLayer)
        viewportLayer.masksToBounds = true
        viewportLayer.addSublayer(photoLayer)

        photoLayer.shadowColor = NSColor.black.cgColor
        photoLayer.shadowOffset = CGSize(width: 0, height: -4)
        photoLayer.shadowRadius = 15
        photoLayer.minificationFilter = .linear

        let accent = MeridianTheme.accentColor.cgColor
        cropShade.fillColor = NSColor.black.withAlphaComponent(0.66).cgColor
        cropShade.fillRule = .evenOdd
        cropOutline.fillColor = nil
        cropOutline.strokeColor = accent
        cropOutline.lineWidth = 1.25
        cropOutline.shadowColor = NSColor.black.cgColor
        cropOutline.shadowOpacity = 0.9
        cropOutline.shadowOffset = .zero
        cropOutline.shadowRadius = 1.5
        cropGrid.fillColor = nil
        cropGrid.strokeColor = NSColor.white.withAlphaComponent(0.38).cgColor
        cropGrid.lineWidth = 0.65
        cropHandles.fillColor = accent
        cropHandles.strokeColor = NSColor.black.withAlphaComponent(0.7).cgColor
        cropHandles.lineWidth = 1
        for cropLayer in cropLayers {
            cropLayer.isHidden = true
            viewportLayer.addSublayer(cropLayer)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityDisplayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    private var cropLayers: [CAShapeLayer] { [cropShade, cropOutline, cropGrid, cropHandles] }

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }
    private var size: CGSize {
        guard let preview else { return .zero }
        return turns.isMultiple(of: 2) ? preview.pixels : CGSize(width: preview.pixels.height, height: preview.pixels.width)
    }

    private var viewport: CGRect {
        CGRect(x: bounds.minX + insets.left, y: bounds.minY + insets.top,
               width: max(0, bounds.width - insets.left - insets.right),
               height: max(0, bounds.height - insets.top - insets.bottom))
    }

    private var fitScale: CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        let inset: CGFloat = crop == nil ? 0 : 26
        let width = max(viewport.width - 2 * inset, 1)
        let height = max(viewport.height - 2 * inset, 1)
        return min(1, width * backing / size.width, height * backing / size.height)
    }

    private var scale: CGFloat { cameraScale ?? fitScale }

    private var rasterFrame: CGRect {
        let width = size.width * scale / backing
        let height = size.height * scale / backing
        return CGRect(x: viewport.midX - width / 2 + offset.x,
                      y: viewport.midY - height / 2 + offset.y, width: width, height: height)
    }

    func update(entry: URL, preview: ImagePreview, turns: Int, crop: CGRect?, ratio: CGFloat?,
                command: CameraCommand, insets: NSEdgeInsets, isCurrent: Bool = true, reduceMotion: Bool = false) {
        let previousViewport = viewport
        let changedPhoto = self.entry != entry
        let animatePhotoChange = changedPhoto && self.entry != nil && isCurrent && !reduceMotion
        let changedRaster = self.preview?.image !== preview.image
        if changedPhoto {
            self.entry = entry
            cameraScale = nil
            offset = .zero
            // A nova imagem entra junto com a transição em `refreshDisplay`.
            stopAnimation(restoringStill: false)
        }
        if changedPhoto || self.isCurrent != isCurrent { lastCameraReport = nil }
        if (changedPhoto || !isCurrent) && cropDrag != nil { endDrag() }
        self.isCurrent = isCurrent
        self.reduceMotion = reduceMotion
        self.insets = insets
        self.preview = preview
        if isCurrent || changedPhoto {
            self.turns = turns
            self.crop = crop
            self.ratio = ratio
        }
        if cameraScale != nil, previousViewport != viewport {
            // Keep the same part of the photo in place when the controls appear or disappear.
            offset.x += previousViewport.midX - viewport.midX
            offset.y += previousViewport.midY - viewport.midY
            clampOffset()
        }
        if isCurrent, commandID != command.id {
            commandID = command.id
            lastCameraReport = nil
            let center = CGPoint(x: viewport.midX, y: viewport.midY)
            switch command.action {
            case .fit:
                cameraScale = nil
                offset = .zero
            case .actual:
                cameraScale = 1
                offset = .zero
            case .closer:
                setZoom(to: scale * 1.3, around: center)
            case .farther:
                setZoom(to: scale / 1.3, around: center)
            }
        }
        if reduceMotion, viewportLayer.animation(forKey: photoTransitionKey) != nil {
            viewportLayer.removeAnimation(forKey: photoTransitionKey)
        }
        refreshDisplay(changedRaster: changedRaster, animatePhotoChange: animatePhotoChange)
        updateAnimation()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        clampOffset()
        refreshDisplay()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        clampOffset()
        refreshDisplay()
    }

    private func updateLayers(geometry: LayerGeometry) {
        viewportLayer.frame = geometry.viewport
        viewportLayer.contentsScale = geometry.backing
        photoLayer.contentsScale = geometry.backing

        let imageFrame = geometry.image.offsetBy(dx: -geometry.viewport.minX, dy: -geometry.viewport.minY)
        let isSideways = !geometry.turns.isMultiple(of: 2)
        photoLayer.bounds = CGRect(x: 0, y: 0, width: isSideways ? imageFrame.height : imageFrame.width,
                                   height: isSideways ? imageFrame.width : imageFrame.height)
        photoLayer.position = CGPoint(x: imageFrame.midX, y: imageFrame.midY)
        photoLayer.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(geometry.turns) * .pi / 2))
        photoLayer.magnificationFilter = geometry.pixelated ? .nearest : .linear
        photoLayer.shadowOpacity = geometry.castsShadow ? 0.55 : 0
        if geometry.castsShadow, photoLayer.shadowPath?.boundingBox != photoLayer.bounds {
            photoLayer.shadowPath = CGPath(rect: photoLayer.bounds, transform: nil)
        }

        if let crop = geometry.crop {
            updateCropLayers(crop, in: imageFrame, backing: geometry.backing)
        } else if !cropShade.isHidden {
            for cropLayer in cropLayers { cropLayer.isHidden = true }
        }
    }

    private func updateCropLayers(_ crop: CGRect, in frame: CGRect, backing: CGFloat) {
        let selection = projected(crop, onto: frame)
        let outside = CGMutablePath()
        outside.addRect(frame)
        outside.addRect(selection)
        cropShade.path = outside
        cropOutline.path = CGPath(rect: selection, transform: nil)

        let grid = CGMutablePath()
        for index in 1...2 {
            let x = selection.minX + selection.width * CGFloat(index) / 3
            let y = selection.minY + selection.height * CGFloat(index) / 3
            grid.move(to: CGPoint(x: x, y: selection.minY))
            grid.addLine(to: CGPoint(x: x, y: selection.maxY))
            grid.move(to: CGPoint(x: selection.minX, y: y))
            grid.addLine(to: CGPoint(x: selection.maxX, y: y))
        }
        cropGrid.path = grid

        let handles = CGMutablePath()
        for point in corners(of: selection) {
            let handle = CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9)
            handles.addRoundedRect(in: handle, cornerWidth: 2, cornerHeight: 2)
        }
        cropHandles.path = handles

        for cropLayer in cropLayers {
            cropLayer.frame = viewportLayer.bounds
            cropLayer.contentsScale = backing
            cropLayer.isHidden = false
        }
    }

    override func magnify(with event: NSEvent) {
        guard isCurrent else { return }
        zoom(to: scale * max(0.1, 1 + event.magnification), around: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        guard isCurrent else { return }
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            let amount = event.hasPreciseScrollingDeltas ? 0.012 : 0.12
            zoom(to: scale * exp(event.scrollingDeltaY * amount), around: convert(event.locationInWindow, from: nil))
        } else {
            pan(x: event.scrollingDeltaX, y: event.scrollingDeltaY)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isCurrent else { return }
        let point = convert(event.locationInWindow, from: nil)
        var drag: Drag = .pan
        if let crop, !event.modifierFlags.contains(.option) {
            let selection = projected(crop, onto: rasterFrame)
            let handles = corners(of: selection)
            if let index = handles.indices.first(where: { hypot(handles[$0].x - point.x, handles[$0].y - point.y) < 14 }) {
                let normalized = corners(of: crop)
                let opposite = normalized[3 - index]
                let corner = normalized[index]
                let direction = CGPoint(x: corner.x - opposite.x, y: corner.y - opposite.y)
                drag = .resize(opposite, corner, direction)
            } else if selection.contains(point) {
                drag = .moveCrop(crop, normalized(point))
            } else if rasterFrame.contains(point) {
                drag = .startCrop(normalized(point))
            }
        } else if event.clickCount == 2 {
            if cameraScale == nil {
                zoom(to: scale < 0.99 ? 1 : 2, around: point)
            } else {
                cameraScale = nil
                offset = .zero
                refreshDisplay()
            }
            return
        }
        cropDrag = drag
        dragStart = normalized(point)
        switch drag {
        case .pan, .moveCrop: NSCursor.closedHand.set()
        case .resize, .startCrop: NSCursor.crosshair.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isCurrent, let cropDrag else { return }
        let point = normalized(convert(event.locationInWindow, from: nil))
        let selection: CGRect
        switch cropDrag {
        case .pan:
            pan(x: event.deltaX, y: event.deltaY)
            return
        case let .moveCrop(rect, start):
            selection = CropGeometry.moved(rect, dx: point.x - start.x, dy: point.y - start.y)
        case let .resize(anchor, corner, direction):
            let start = dragStart ?? corner
            let pointer = CGPoint(x: corner.x + point.x - start.x, y: corner.y + point.y - start.y)
            selection = CropGeometry.between(anchor: anchor, pointer: pointer, ratio: ratio, direction: direction)
        case let .startCrop(anchor):
            selection = CropGeometry.between(anchor: anchor, pointer: point, ratio: ratio)
        }
        guard !selection.isEmpty else { return }
        crop = selection
        refreshDisplay(reportCamera: false)
        onCrop?(selection)
    }

    override func mouseUp(with event: NSEvent) {
        endDrag()
    }

    private func endDrag() {
        cropDrag = nil
        dragStart = nil
        NSCursor.arrow.set()
    }

    override func otherMouseDragged(with event: NSEvent) {
        if isCurrent, event.buttonNumber == 2 { pan(x: event.deltaX, y: event.deltaY) }
    }

    private func zoom(to value: CGFloat, around anchor: CGPoint) {
        setZoom(to: value, around: anchor)
        refreshDisplay()
    }

    private func setZoom(to value: CGFloat, around anchor: CGPoint) {
        let next = max(min(fitScale, 0.05), min(12, value))
        let relative = next / scale
        offset.x = (offset.x - anchor.x + viewport.midX) * relative + anchor.x - viewport.midX
        offset.y = (offset.y - anchor.y + viewport.midY) * relative + anchor.y - viewport.midY
        cameraScale = next
        clampOffset()
    }

    private func pan(x: CGFloat, y: CGFloat) {
        offset.x += x
        offset.y += y
        clampOffset()
        refreshDisplay(reportCamera: false)
    }

    private func clampOffset() {
        let imageFrame = rasterFrame
        let limitX = max(0, (imageFrame.width - viewport.width) / 2)
        let limitY = max(0, (imageFrame.height - viewport.height) / 2)
        offset.x = min(limitX, max(-limitX, offset.x))
        offset.y = min(limitY, max(-limitY, offset.y))
    }

    private func refreshDisplay(changedRaster: Bool = false, animatePhotoChange: Bool = false, reportCamera: Bool = true) {
        guard let preview else { return }
        let imageFrame = rasterFrame
        let opaque = switch preview.image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: true
        default: false
        }
        let viewport = viewport
        let castsShadow = opaque && imageFrame.width < viewport.width && imageFrame.height < viewport.height
        let geometry = LayerGeometry(viewport: viewport, image: imageFrame, backing: backing, turns: turns,
                                     crop: isCurrent ? crop : nil, pixelated: scale > 2, castsShadow: castsShadow)

        // Image contents change only on decode. Camera changes reposition the same texture.
        if changedRaster || geometry != layerGeometry || animatePhotoChange {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if animatePhotoChange {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.105
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                viewportLayer.add(fade, forKey: photoTransitionKey)
            }
            // Enquanto a animação roda, os quadros dela ocupam a camada; um preview mais nítido só vale para o quadro parado.
            if changedRaster && !showsAnimationFrame { photoLayer.contents = preview.image }
            if geometry != layerGeometry {
                updateLayers(geometry: geometry)
                layerGeometry = geometry
            }
            CATransaction.commit()
        }

        if reportCamera { scheduleCameraReport() }
    }

    // MARK: Imagens animadas

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(windowOcclusionChanged),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimation()
    }

    @objc private func windowOcclusionChanged(_ notification: Notification) {
        updateAnimation()
    }

    @objc private func accessibilityDisplayOptionsChanged(_ notification: Notification) {
        updateAnimation()
    }

    /// Toca a animação só para o arquivo atual, fora do recorte, com a janela visível e sem "Reduzir movimento".
    /// Fora da janela ou em outro arquivo, o reprodutor é descartado; no recorte ou com a janela encoberta, só pausa.
    private func updateAnimation() {
        let motionReduced = reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard let entry, let preview, preview.isAnimated, isCurrent, !motionReduced, let window else {
            stopAnimation()
            return
        }
        let player: AnimatedImagePlayer
        if let current = animationPlayer, current.url == entry {
            player = current
        } else {
            stopAnimation()
            let limit = min(Self.animationFrameLimit, Int(max(preview.pixels.width, preview.pixels.height)))
            player = AnimatedImagePlayer(url: entry, maxPixel: limit)
            player.onFrame = { [weak self] frame in self?.showAnimationFrame(frame) }
            animationPlayer = player
        }
        if crop == nil && window.occlusionState.contains(.visible) {
            player.play()
        } else {
            // No recorte, o quadro principal fica parado: é ele que o recorte e "Salvar cópia" usam.
            player.pause()
            showStillImage()
        }
    }

    private func stopAnimation(restoringStill: Bool = true) {
        animationPlayer?.stop()
        animationPlayer = nil
        if restoringStill {
            showStillImage()
        } else {
            showsAnimationFrame = false
        }
    }

    private func showAnimationFrame(_ frame: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        photoLayer.contents = frame
        CATransaction.commit()
        showsAnimationFrame = true
    }

    private func showStillImage() {
        guard showsAnimationFrame else { return }
        showsAnimationFrame = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        photoLayer.contents = preview?.image
        CATransaction.commit()
    }

    private var cameraReport: CameraReport? {
        guard isCurrent, let entry, bounds.width > 0, bounds.height > 0 else { return nil }
        let desiredPixels = Int(min(6144, ceil(max(size.width, size.height) * min(scale, 1))))
        let frame = rasterFrame
        return CameraReport(entry: entry, zoom: scale, fits: cameraScale == nil,
                            fillsWindow: frame.width >= bounds.width && frame.height >= bounds.height,
                            desiredPixels: desiredPixels)
    }

    private func scheduleCameraReport() {
        guard !cameraReportPending, let report = cameraReport, report != lastCameraReport else { return }
        cameraReportPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.cameraReportPending = false
            guard let report = self.cameraReport, report != self.lastCameraReport else { return }
            self.lastCameraReport = report
            self.onCamera?(report.zoom, report.fits, report.fillsWindow, report.desiredPixels, report.entry)
        }
    }

    private func projected(_ rect: CGRect, onto frame: CGRect) -> CGRect {
        return CGRect(x: frame.minX + rect.minX * frame.width, y: frame.minY + rect.minY * frame.height,
                      width: rect.width * frame.width, height: rect.height * frame.height)
    }

    private func normalized(_ point: CGPoint) -> CGPoint {
        let frame = rasterFrame
        guard frame.width > 0, frame.height > 0 else { return .zero }
        return CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
    }

    private func corners(of rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
         CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
    }
}
