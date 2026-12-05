import AppKit
import SwiftUI

struct ImageCanvas: NSViewRepresentable {
    @ObservedObject var model: ViewerModel
    let entry: ImageEntry
    let preview: ImagePreview
    let insets: NSEdgeInsets

    func makeNSView(context: Context) -> RasterView { RasterView() }

    func updateNSView(_ view: RasterView, context: Context) {
        view.onCrop = { [weak model] rect in model?.updateCrop(rect) }
        view.onCamera = { [weak model] zoom, fits, fillsWindow, desiredPixels, entry in
            model?.cameraChanged(zoom: zoom, fits: fits, fillsWindow: fillsWindow, desiredPixels: desiredPixels, entry: entry)
        }
        view.update(entry: entry.url, preview: preview, turns: model.turns,
                    crop: model.cropMode ? model.cropRect : nil, ratio: model.normalizedCropRatio,
                    command: model.camera, insets: insets)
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

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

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
        let inset: CGFloat = crop == nil ? 14 : 26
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
                command: CameraCommand, insets: NSEdgeInsets) {
        let previousViewport = viewport
        if self.entry != entry {
            self.entry = entry
            cameraScale = nil
            offset = .zero
        }
        self.insets = insets
        self.preview = preview
        self.turns = turns
        self.crop = crop
        self.ratio = ratio
        if cameraScale != nil, previousViewport != viewport {
            // Keep the same part of the photo in place when the controls appear or disappear.
            offset.x += previousViewport.midX - viewport.midX
            offset.y += previousViewport.midY - viewport.midY
            clampOffset()
        }
        if commandID != command.id {
            commandID = command.id
            let center = CGPoint(x: viewport.midX, y: viewport.midY)
            switch command.action {
            case .fit:
                cameraScale = nil
                offset = .zero
            case .actual:
                cameraScale = 1
                offset = .zero
            case .closer:
                zoom(to: scale * 1.3, around: center)
            case .farther:
                zoom(to: scale / 1.3, around: center)
            }
        }
        redraw()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        clampOffset()
        redraw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        clampOffset()
        redraw()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let preview, let context = NSGraphicsContext.current?.cgContext else { return }
        let imageFrame = rasterFrame
        context.saveGState()
        context.clip(to: viewport)
        context.saveGState()
        if imageFrame.width < viewport.width, imageFrame.height < viewport.height {
            context.setShadow(offset: CGSize(width: 0, height: -4), blur: 19, color: NSColor.black.withAlphaComponent(0.65).cgColor)
        }
        context.interpolationQuality = scale > 2 ? .none : .high
        context.translateBy(x: imageFrame.midX, y: imageFrame.midY)
        context.rotate(by: CGFloat(turns) * .pi / 2)
        context.scaleBy(x: 1, y: -1)
        let width = preview.pixels.width * scale / backing
        let height = preview.pixels.height * scale / backing
        context.draw(preview.image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        context.restoreGState()
        if let crop { drawCrop(crop, imageFrame: imageFrame, in: context) }
        context.restoreGState()
    }

    private func drawCrop(_ rect: CGRect, imageFrame: CGRect, in context: CGContext) {
        let selection = projected(rect)
        let outside = CGMutablePath()
        outside.addRect(imageFrame)
        outside.addRect(selection)
        context.addPath(outside)
        context.setFillColor(NSColor.black.withAlphaComponent(0.66).cgColor)
        context.drawPath(using: .eoFill)

        let accent = NSColor(srgbRed: 1, green: 0.80, blue: 0.55, alpha: 1)
        context.setStrokeColor(accent.cgColor)
        context.setLineWidth(1.25)
        context.stroke(selection)

        context.setStrokeColor(NSColor.white.withAlphaComponent(0.38).cgColor)
        context.setLineWidth(0.65)
        for index in 1...2 {
            let x = selection.minX + selection.width * CGFloat(index) / 3
            let y = selection.minY + selection.height * CGFloat(index) / 3
            context.move(to: CGPoint(x: x, y: selection.minY))
            context.addLine(to: CGPoint(x: x, y: selection.maxY))
            context.move(to: CGPoint(x: selection.minX, y: y))
            context.addLine(to: CGPoint(x: selection.maxX, y: y))
        }
        context.strokePath()

        for point in corners(of: selection) {
            let handle = CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9)
            let path = CGPath(roundedRect: handle, cornerWidth: 2, cornerHeight: 2, transform: nil)
            context.addPath(path)
            context.setFillColor(accent.cgColor)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.7).cgColor)
            context.setLineWidth(1)
            context.drawPath(using: .fillStroke)
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(to: scale * max(0.1, 1 + event.magnification), around: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            let amount = event.hasPreciseScrollingDeltas ? 0.012 : 0.12
            zoom(to: scale * exp(event.scrollingDeltaY * amount), around: convert(event.locationInWindow, from: nil))
        } else {
            pan(x: event.scrollingDeltaX, y: event.scrollingDeltaY)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        var drag: Drag = .pan
        if let crop, !event.modifierFlags.contains(.option) {
            let selection = projected(crop)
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
                redraw()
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
        let point = normalized(convert(event.locationInWindow, from: nil))
        guard let cropDrag else { return }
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
        needsDisplay = true
        onCrop?(selection)
    }

    override func mouseUp(with event: NSEvent) {
        cropDrag = nil
        dragStart = nil
        NSCursor.arrow.set()
    }

    override func otherMouseDragged(with event: NSEvent) {
        if event.buttonNumber == 2 { pan(x: event.deltaX, y: event.deltaY) }
    }

    private func zoom(to value: CGFloat, around anchor: CGPoint) {
        let next = max(min(fitScale, 0.05), min(12, value))
        let relative = next / scale
        offset.x = (offset.x - anchor.x + viewport.midX) * relative + anchor.x - viewport.midX
        offset.y = (offset.y - anchor.y + viewport.midY) * relative + anchor.y - viewport.midY
        cameraScale = next
        clampOffset()
        redraw()
    }

    private func pan(x: CGFloat, y: CGFloat) {
        offset.x += x
        offset.y += y
        clampOffset()
        redraw()
    }

    private func clampOffset() {
        let imageFrame = rasterFrame
        let limitX = max(0, (imageFrame.width - viewport.width) / 2)
        let limitY = max(0, (imageFrame.height - viewport.height) / 2)
        offset.x = min(limitX, max(-limitX, offset.x))
        offset.y = min(limitY, max(-limitY, offset.y))
    }

    private func redraw() {
        needsDisplay = true
        guard entry != nil, !cameraReportPending else { return }
        cameraReportPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.cameraReportPending = false
            guard let entry = self.entry, self.bounds.width > 0, self.bounds.height > 0 else { return }
            let desiredPixels = Int(min(6144, ceil(max(self.size.width, self.size.height) * min(self.scale, 1))))
            let frame = self.rasterFrame
            let fillsWindow = frame.width >= self.bounds.width && frame.height >= self.bounds.height
            self.onCamera?(self.scale, self.cameraScale == nil, fillsWindow, desiredPixels, entry)
        }
    }

    private func projected(_ rect: CGRect) -> CGRect {
        let frame = rasterFrame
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
