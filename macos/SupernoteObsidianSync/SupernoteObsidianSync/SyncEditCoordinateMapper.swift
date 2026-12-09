import Foundation
import CoreGraphics

enum SyncEditResizeHandle: CaseIterable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft:
            return CGPoint(x: rect.minX, y: rect.minY)
        case .top:
            return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight:
            return CGPoint(x: rect.maxX, y: rect.minY)
        case .right:
            return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight:
            return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom:
            return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft:
            return CGPoint(x: rect.minX, y: rect.maxY)
        case .left:
            return CGPoint(x: rect.minX, y: rect.midY)
        }
    }
}

enum SyncEditZoomMode: Equatable {
    case fit
    case custom(CGFloat)

    static let presets: [CGFloat] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0]
    static let minFactor: CGFloat = 0.5
    static let maxFactor: CGFloat = 4.0

    var factor: CGFloat {
        switch self {
        case .fit:
            return 1.0
        case .custom(let value):
            return min(max(value, Self.minFactor), Self.maxFactor)
        }
    }

    var displayLabel: String {
        switch self {
        case .fit:
            return "Fit"
        case .custom:
            return "\(Int((factor * 100.0).rounded()))%"
        }
    }

    var canZoomIn: Bool {
        factor < (Self.presets.last ?? Self.maxFactor) - 0.001
    }

    var canZoomOut: Bool {
        factor > (Self.presets.first ?? Self.minFactor) + 0.001
    }

    func zoomedIn() -> SyncEditZoomMode {
        let current = factor
        if let next = Self.presets.first(where: { $0 > current + 0.001 }) {
            return .custom(next)
        }
        return .custom(Self.presets.last ?? Self.maxFactor)
    }

    func zoomedOut() -> SyncEditZoomMode {
        let current = factor
        if let previous = Self.presets.last(where: { $0 < current - 0.001 }) {
            return .custom(previous)
        }
        return .custom(Self.presets.first ?? Self.minFactor)
    }
}

struct SyncEditCanvasInsets: Equatable {
    let leading: CGFloat
    let trailing: CGFloat
    let top: CGFloat
    let bottom: CGFloat

    var horizontal: CGFloat { leading + trailing }
    var vertical: CGFloat { top + bottom }
}

enum SyncEditCoordinateMapper {
    static let handleGutter: CGFloat = 14

    static func displaySize(
        imageSize: CGSize,
        viewportSize: CGSize,
        insets: SyncEditCanvasInsets,
        zoomMode: SyncEditZoomMode
    ) -> CGSize {
        let safeImageWidth = max(1, imageSize.width)
        let safeImageHeight = max(1, imageSize.height)
        let availWidth = max(1, viewportSize.width - insets.horizontal)
        let availHeight = max(1, viewportSize.height - insets.vertical)
        let fitScale = min(availWidth / safeImageWidth, availHeight / safeImageHeight)
        let zoomFactor = zoomMode.factor
        return CGSize(
            width: max(1, safeImageWidth * fitScale * zoomFactor),
            height: max(1, safeImageHeight * fitScale * zoomFactor)
        )
    }

    static func pageRect(
        for displaySize: CGSize,
        handleGutter: CGFloat = SyncEditCoordinateMapper.handleGutter
    ) -> CGRect {
        CGRect(
            x: handleGutter,
            y: handleGutter,
            width: max(1, displaySize.width),
            height: max(1, displaySize.height)
        )
    }

    static func canvasSize(
        for displaySize: CGSize,
        handleGutter: CGFloat = SyncEditCoordinateMapper.handleGutter
    ) -> CGSize {
        CGSize(
            width: max(1, displaySize.width) + handleGutter * 2,
            height: max(1, displaySize.height) + handleGutter * 2
        )
    }

    static func clampPoint(_ point: CGPoint, to pageRect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, pageRect.minX), pageRect.maxX),
            y: min(max(point.y, pageRect.minY), pageRect.maxY)
        )
    }

    static func denormalizeBox(_ box: [Int], in pageRect: CGRect) -> CGRect {
        guard box.count == 4 else { return .zero }
        let ymin = CGFloat(box[0]) / 1000.0
        let xmin = CGFloat(box[1]) / 1000.0
        let ymax = CGFloat(box[2]) / 1000.0
        let xmax = CGFloat(box[3]) / 1000.0
        return CGRect(
            x: pageRect.minX + xmin * pageRect.width,
            y: pageRect.minY + ymin * pageRect.height,
            width: (xmax - xmin) * pageRect.width,
            height: (ymax - ymin) * pageRect.height
        )
    }

    static func normalizeRect(
        start: CGPoint,
        end: CGPoint,
        in pageRect: CGRect,
        minVisualSize: CGFloat = 12
    ) -> [Int]? {
        guard pageRect.width > 10, pageRect.height > 10 else {
            return nil
        }

        let clampedStart = clampPoint(start, to: pageRect)
        let clampedEnd = clampPoint(end, to: pageRect)
        let minX = min(clampedStart.x, clampedEnd.x)
        let maxX = max(clampedStart.x, clampedEnd.x)
        let minY = min(clampedStart.y, clampedEnd.y)
        let maxY = max(clampedStart.y, clampedEnd.y)

        guard (maxX - minX) >= minVisualSize, (maxY - minY) >= minVisualSize else {
            return nil
        }

        let xmin = Int((((minX - pageRect.minX) / pageRect.width) * 1000.0).rounded())
        let xmax = Int((((maxX - pageRect.minX) / pageRect.width) * 1000.0).rounded())
        let ymin = Int((((minY - pageRect.minY) / pageRect.height) * 1000.0).rounded())
        let ymax = Int((((maxY - pageRect.minY) / pageRect.height) * 1000.0).rounded())

        let box = [
            max(0, min(1000, ymin)),
            max(0, min(1000, xmin)),
            max(0, min(1000, ymax)),
            max(0, min(1000, xmax))
        ]
        guard box[0] < box[2] && box[1] < box[3] else {
            return nil
        }
        return box
    }

    static func movedBox(
        initialBox: [Int],
        translation: CGSize,
        in pageRect: CGRect
    ) -> [Int] {
        guard initialBox.count == 4, pageRect.width > 1, pageRect.height > 1 else {
            return initialBox
        }

        let dx = Int(((translation.width / pageRect.width) * 1000.0).rounded())
        let dy = Int(((translation.height / pageRect.height) * 1000.0).rounded())
        let height = initialBox[2] - initialBox[0]
        let width = initialBox[3] - initialBox[1]
        let clampedDX = min(max(dx, -initialBox[1]), 1000 - initialBox[3])
        let clampedDY = min(max(dy, -initialBox[0]), 1000 - initialBox[2])
        let newYMin = initialBox[0] + clampedDY
        let newXMin = initialBox[1] + clampedDX
        return [newYMin, newXMin, newYMin + height, newXMin + width]
    }

    static func resizedBox(
        initialBox: [Int],
        handle: SyncEditResizeHandle,
        translation: CGSize,
        in pageRect: CGRect,
        minSize: Int = 20
    ) -> [Int] {
        guard initialBox.count == 4, pageRect.width > 1, pageRect.height > 1 else {
            return initialBox
        }

        let dx = Int(((translation.width / pageRect.width) * 1000.0).rounded())
        let dy = Int(((translation.height / pageRect.height) * 1000.0).rounded())
        var ymin = initialBox[0]
        var xmin = initialBox[1]
        var ymax = initialBox[2]
        var xmax = initialBox[3]

        switch handle {
        case .topLeft:
            ymin = min(ymax - minSize, max(0, ymin + dy))
            xmin = min(xmax - minSize, max(0, xmin + dx))
        case .top:
            ymin = min(ymax - minSize, max(0, ymin + dy))
        case .topRight:
            ymin = min(ymax - minSize, max(0, ymin + dy))
            xmax = max(xmin + minSize, min(1000, xmax + dx))
        case .right:
            xmax = max(xmin + minSize, min(1000, xmax + dx))
        case .bottomRight:
            ymax = max(ymin + minSize, min(1000, ymax + dy))
            xmax = max(xmin + minSize, min(1000, xmax + dx))
        case .bottom:
            ymax = max(ymin + minSize, min(1000, ymax + dy))
        case .bottomLeft:
            ymax = max(ymin + minSize, min(1000, ymax + dy))
            xmin = min(xmax - minSize, max(0, xmin + dx))
        case .left:
            xmin = min(xmax - minSize, max(0, xmin + dx))
        }
        return [ymin, xmin, ymax, xmax]
    }
}
