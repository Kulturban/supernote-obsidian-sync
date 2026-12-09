import Foundation
import CoreGraphics

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }
}

private func runCoordinateTests() {
    let insets = SyncEditCanvasInsets(leading: 36, trailing: 36, top: 24, bottom: 84)
    let viewportSizes = [
        CGSize(width: 960, height: 680),
        CGSize(width: 1280, height: 860),
        CGSize(width: 1440, height: 900)
    ]
    let pageSizes = [
        CGSize(width: 1404, height: 1872), // Supernote A5X portrait
        CGSize(width: 1872, height: 1404)  // Supernote A5X landscape
    ]
    let zoomModes: [SyncEditZoomMode] = [
        .custom(0.5),
        .fit,
        .custom(1.25),
        .custom(1.5),
        .custom(2.0),
        .custom(3.0)
    ]

    let sampleBox = [125, 240, 680, 815]

    // 1. Round-trip & fractional coordinate invariance across all zoom levels & aspect ratios
    for imageSize in pageSizes {
        for viewport in viewportSizes {
            for zoom in zoomModes {
                let display = SyncEditCoordinateMapper.displaySize(
                    imageSize: imageSize,
                    viewportSize: viewport,
                    insets: insets,
                    zoomMode: zoom
                )
                let pageRect = SyncEditCoordinateMapper.pageRect(for: display)
                let canvasSize = SyncEditCoordinateMapper.canvasSize(for: display)

                expect(
                    abs(canvasSize.width - (pageRect.width + SyncEditCoordinateMapper.handleGutter * 2)) < 1e-6,
                    "Canvas width includes exact handle gutters"
                )
                expect(
                    abs(canvasSize.height - (pageRect.height + SyncEditCoordinateMapper.handleGutter * 2)) < 1e-6,
                    "Canvas height includes exact handle gutters"
                )

                let rect = SyncEditCoordinateMapper.denormalizeBox(sampleBox, in: pageRect)
                let normMinX = (rect.minX - pageRect.minX) / pageRect.width
                let normMinY = (rect.minY - pageRect.minY) / pageRect.height
                let normMaxX = (rect.maxX - pageRect.minX) / pageRect.width
                let normMaxY = (rect.maxY - pageRect.minY) / pageRect.height

                expect(abs(normMinY - 0.125) < 1e-9, "ymin invariant at zoom \(zoom.displayLabel)")
                expect(abs(normMinX - 0.240) < 1e-9, "xmin invariant at zoom \(zoom.displayLabel)")
                expect(abs(normMaxY - 0.680) < 1e-9, "ymax invariant at zoom \(zoom.displayLabel)")
                expect(abs(normMaxX - 0.815) < 1e-9, "xmax invariant at zoom \(zoom.displayLabel)")

                let roundTripped = SyncEditCoordinateMapper.normalizeRect(
                    start: CGPoint(x: rect.minX, y: rect.minY),
                    end: CGPoint(x: rect.maxX, y: rect.maxY),
                    in: pageRect
                )
                expect(
                    roundTripped == sampleBox,
                    "Round-trip failed at zoom \(zoom.displayLabel): got \(String(describing: roundTripped))"
                )
            }
        }
    }

    // 2. Move invariance across zoom levels & boundary clamping
    let testPageSize = CGSize(width: 1404, height: 1872)
    let testViewport = CGSize(width: 1100, height: 800)
    for zoom in zoomModes {
        let display = SyncEditCoordinateMapper.displaySize(
            imageSize: testPageSize,
            viewportSize: testViewport,
            insets: insets,
            zoomMode: zoom
        )
        let pageRect = SyncEditCoordinateMapper.pageRect(for: display)
        let translation = CGSize(width: pageRect.width * 0.10, height: pageRect.height * -0.05)
        let moved = SyncEditCoordinateMapper.movedBox(
            initialBox: sampleBox,
            translation: translation,
            in: pageRect
        )
        expect(
            moved == [75, 340, 630, 915],
            "Moved box invariant mismatch at zoom \(zoom.displayLabel): \(moved)"
        )
    }

    let fitDisplay = SyncEditCoordinateMapper.displaySize(
        imageSize: testPageSize,
        viewportSize: testViewport,
        insets: insets,
        zoomMode: .fit
    )
    let fitRect = SyncEditCoordinateMapper.pageRect(for: fitDisplay)
    let clampedMove = SyncEditCoordinateMapper.movedBox(
        initialBox: sampleBox,
        translation: CGSize(width: fitRect.width * 2.0, height: fitRect.height * 2.0),
        in: fitRect
    )
    expect(
        clampedMove == [445, 425, 1000, 1000],
        "Move clamping should keep exact box dimensions [555x575], got \(clampedMove)"
    )

    // 3. Resize all 8 handles & minimum size guard
    let initial = [200, 200, 600, 600]
    let delta = CGSize(width: fitRect.width * 0.05, height: fitRect.height * -0.04) // +50 x, -40 y
    let expectedResizes: [(SyncEditResizeHandle, [Int])] = [
        (.topLeft, [160, 250, 600, 600]),
        (.top, [160, 200, 600, 600]),
        (.topRight, [160, 200, 600, 650]),
        (.right, [200, 200, 600, 650]),
        (.bottomRight, [200, 200, 560, 650]),
        (.bottom, [200, 200, 560, 600]),
        (.bottomLeft, [200, 250, 560, 600]),
        (.left, [200, 250, 600, 600])
    ]
    for (handle, expected) in expectedResizes {
        let actual = SyncEditCoordinateMapper.resizedBox(
            initialBox: initial,
            handle: handle,
            translation: delta,
            in: fitRect
        )
        expect(actual == expected, "Resize \(handle) expected \(expected), got \(actual)")
    }

    let minSizeGuard = SyncEditCoordinateMapper.resizedBox(
        initialBox: initial,
        handle: .left,
        translation: CGSize(width: fitRect.width * 0.90, height: 0),
        in: fitRect
    )
    expect(minSizeGuard == [200, 580, 600, 600], "Min size 20 expected, got \(minSizeGuard)")

    // 4. Clamping drags starting or ending in the handle gutter outside pageRect
    let gutterBox = SyncEditCoordinateMapper.normalizeRect(
        start: CGPoint(x: 2, y: 2),
        end: CGPoint(x: fitRect.maxX + 10, y: fitRect.maxY + 10),
        in: fitRect
    )
    expect(gutterBox == [0, 0, 1000, 1000], "Gutter clamp should cover full page, got \(String(describing: gutterBox))")

    // 5. Zoom stepping presets
    expect(SyncEditZoomMode.fit.zoomedIn() == .custom(1.25), "Fit zoom in -> 125%")
    expect(SyncEditZoomMode.fit.zoomedOut() == .custom(0.75), "Fit zoom out -> 75%")
    expect(SyncEditZoomMode.fit.displayLabel == "Fit", "Fit label")
    expect(SyncEditZoomMode.custom(1.5).displayLabel == "150%", "150% label")

    print("All SyncEditCoordinateMapper tests passed!")
}

@main
struct SyncEditCoordinateTestRunner {
    static func main() {
        runCoordinateTests()
    }
}
