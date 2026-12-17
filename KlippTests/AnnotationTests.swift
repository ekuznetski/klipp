import CoreGraphics
import Foundation
import Testing
@testable import KlippCore

struct AnnotationTests {
    private let renderer = AnnotationRenderer(scale: 2)
    private let red = RGBA(1, 0, 0)

    private func blank(_ w: Int = 200, _ h: Int = 120, gray: CGFloat = 0.5) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(gray: gray, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    /// RGB of a pixel, (x, y) with y measured from the top.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        return (Int(p[0]), Int(p[1]), Int(p[2]))
    }

    @Test func flattenKeepsSizeAndDrawsRectangleOutlineAtTheRightPlace() {
        let rect = Annotation(kind: .rectangle(CGRect(x: 20, y: 10, width: 100, height: 60)), color: red, size: .medium)
        let out = renderer.flatten([rect], original: blank())!
        #expect(out.width == 200 && out.height == 120)
        #expect(pixel(out, 70, 10).r > 200 && pixel(out, 70, 10).g < 60, "top edge, measured from the top")
        #expect(pixel(out, 70, 40) == pixel(blank(), 70, 40), "inside stays untouched")
    }

    @Test func shapesCastALightShadowDownwardButHighlightsAndHideShapesDoNot() {
        let solid = Annotation(kind: .solid(CGRect(x: 40, y: 30, width: 100, height: 40)), color: red, size: .medium)
        let out = renderer.flatten([solid], original: blank(gray: 1))!
        let below = pixel(out, 90, 71), above = pixel(out, 90, 28)
        #expect(below.r < 245, "shadow just under the bottom edge")
        #expect(below.r < above.r, "the shadow falls down, not up")
        #expect(pixel(out, 90, 90) == pixel(blank(gray: 1), 90, 90), "and stays close to the shape")
        let hide = Annotation(kind: .pixelate(CGRect(x: 40, y: 30, width: 100, height: 40)), color: red, size: .medium)
        #expect(pixel(renderer.flatten([hide], original: blank(gray: 1))!, 90, 71) == pixel(blank(gray: 1), 90, 71))
    }

    @Test func roundedCornersLeaveTheCornerPixelEmpty() {
        let rect = Annotation(kind: .rectangle(CGRect(x: 20, y: 20, width: 100, height: 60)), color: red, size: .small)
        let out = renderer.flatten([rect], original: blank())!
        #expect(pixel(out, 20, 20).r < 200, "corner is rounded off")
        #expect(pixel(out, 70, 20).r > 200)
    }

    @Test func textHasASolidBackgroundAndContrastingInk() {
        // Far enough from the edges that the background stays inside the image (no canvas growth).
        let text = Annotation(kind: .text(origin: CGPoint(x: 40, y: 40), string: "Hi"), color: red, size: .medium)
        let frame = renderer.bounds(text)
        let out = renderer.flatten([text], original: blank())!
        let corner = pixel(out, Int(frame.minX) + 2, Int(frame.minY) + 2)
        #expect(corner.r > 200 && corner.g < 60, "background pill in the annotation colour")
        var white = 0
        for x in Int(frame.minX)..<Int(frame.maxX) { if pixel(out, x, Int(frame.midY)).g > 200 { white += 1 } }
        #expect(white > 3, "white glyphs on a dark background")
    }

    @Test func pixelateMakesUniformBlocksFromTheOriginal() {
        let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        for x in 0..<64 { ctx.setFillColor(CGColor(gray: x % 2 == 0 ? 0 : 1, alpha: 1)); ctx.fill(CGRect(x: x, y: 0, width: 1, height: 64)) }
        let stripes = ctx.makeImage()!
        let px = Annotation(kind: .pixelate(CGRect(x: 0, y: 0, width: 64, height: 64)), color: red, size: .medium)
        let out = renderer.flatten([px], original: stripes)!
        // A block away from the rounded corners: pixels 16-31.
        #expect(pixel(out, 16, 16) == pixel(out, 31, 31), "one 16-pixel block (8 pt at 2x) is one colour")
        #expect(pixel(out, 16, 16).r > 40 && pixel(out, 16, 16).r < 215, "stripes averaged, not kept")
        let partial = Annotation(kind: .pixelate(CGRect(x: 10, y: 10, width: 20, height: 20)), color: red, size: .medium)
        let cut = renderer.flatten([partial], original: stripes)!
        #expect(pixel(cut, 29, 29).r > 40 && pixel(cut, 29, 29).r < 215, "covers the whole rect, right and bottom edges too")
        #expect(pixel(cut, 31, 31) == pixel(stripes, 31, 31), "nothing outside the rect changes")
    }

    @Test func hitTestPicksOutlinesNotTheInsideOfHollowShapes() {
        let rect = Annotation(kind: .rectangle(CGRect(x: 20, y: 20, width: 100, height: 60)), color: red, size: .medium)
        #expect(renderer.hitTest(rect, at: CGPoint(x: 70, y: 21)))
        #expect(!renderer.hitTest(rect, at: CGPoint(x: 70, y: 50)))
        let arrow = Annotation(kind: .arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0)), color: red, size: .small)
        #expect(renderer.hitTest(arrow, at: CGPoint(x: 50, y: 5)))
        #expect(!renderer.hitTest(arrow, at: CGPoint(x: 50, y: 40)))
    }

    @Test func documentRoundTripsAndReadsTheEmptyFileFromCapture() throws {
        let doc = AnnotationDocument(scale: 2, shapes: [
            Annotation(kind: .pen(points: [CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)], style: .ink, strength: 0.3,
                                  penVersion: AnnotationDocument.currentPenVersion), color: red, size: .large),
            Annotation(kind: .text(origin: CGPoint(x: 5, y: 6), string: "a\nb"), color: RGBA(1, 1, 1), size: .small),
        ])
        #expect(try AnnotationDocument.decode(doc.encoded(), fallbackScale: 1) == doc)
        let fromCapture = try AnnotationDocument.decode(CaptureStore.emptyAnnotations, fallbackScale: 2)
        #expect(fromCapture.scale == 2 && fromCapture.shapes.isEmpty)
    }

    @Test func liveDragUndoesAsOneStepAndRedoRestores() {
        var model = EditorModel()
        let a = Annotation(kind: .rectangle(CGRect(x: 0, y: 0, width: 10, height: 10)), color: red, size: .small)
        model.commit { $0.append(a) }
        for i in 1...5 { model.preview { $0[0] = a.moved(by: CGVector(dx: CGFloat(i), dy: 0)) } }
        model.endLive()
        #expect(model.shapes[0] == a.moved(by: CGVector(dx: 5, dy: 0)))
        model.undo()
        #expect(model.shapes == [a])
        model.undo()
        #expect(model.shapes.isEmpty)
        model.redo(); model.redo()
        #expect(model.shapes[0] == a.moved(by: CGVector(dx: 5, dy: 0)))
        #expect(!model.canRedo)
    }

    @Test func newEditClearsRedoAndDeleteClearsSelection() {
        var model = EditorModel()
        let a = Annotation(kind: .rectangle(CGRect(x: 0, y: 0, width: 10, height: 10)), color: red, size: .small)
        model.commit { $0.append(a) }
        model.selection = [a.id]
        model.delete(a.id)
        #expect(model.selection.isEmpty && model.shapes.isEmpty)
        model.undo()
        model.commit { $0.append(a.moved(by: CGVector(dx: 1, dy: 1))) }
        #expect(!model.canRedo)
    }

    @Test func revisionMovesOnShapeChangesOnly() {
        var model = EditorModel()
        let a = Annotation(kind: .rectangle(CGRect(x: 0, y: 0, width: 10, height: 10)), color: red, size: .small)
        model.commit { $0.append(a) }
        let r = model.revision
        model.selection = [a.id]
        #expect(model.revision == r)
        model.update(a.id) { $0.size = .large }
        #expect(model.revision > r)
    }

    @Test func clickedShapeComesToTheTopAsOneUndoStepWithItsDrag() {
        var model = EditorModel()
        let text = Annotation(kind: .text(origin: .zero, string: "a"), color: red, size: .small)
        let arrow = Annotation(kind: .arrow(from: .zero, to: CGPoint(x: 20, y: 0)), color: red, size: .small)
        model.commit { $0 += [text, arrow] }
        model.selection = [text.id]
        model.raiseSelection()
        model.preview { $0[1] = $0[1].moved(by: CGVector(dx: 5, dy: 0)) }
        model.endLive()
        #expect(model.shapes.map(\.id) == [arrow.id, text.id])
        model.undo()
        #expect(model.shapes == [text, arrow])
    }

    @Test func raisingTheTopShapeLeavesNoUndoStep() {
        var model = EditorModel()
        let a = Annotation(kind: .rectangle(CGRect(x: 0, y: 0, width: 10, height: 10)), color: red, size: .small)
        let b = Annotation(kind: .ellipse(CGRect(x: 0, y: 0, width: 10, height: 10)), color: red, size: .small)
        let c = Annotation(kind: .counter(center: .zero, number: 1), color: red, size: .small)
        model.commit { $0 += [a, b, c] }
        let r = model.revision
        model.selection = [c.id]
        model.raiseSelection()
        model.endLive()
        #expect(model.revision == r)
        // A group keeps its own order when raised.
        model.selection = [a.id, b.id]
        model.raiseSelection()
        model.endLive()
        #expect(model.shapes.map(\.id) == [c.id, a.id, b.id])
    }

    @Test func expandingMovesShapesWithTheImageDropsTheCropAndUndoesInOneStep() {
        let arrow = Annotation(kind: .arrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 50, y: 30)), color: red, size: .small)
        var model = EditorModel(shapes: [arrow], crop: CGRect(x: 0, y: 0, width: 40, height: 40))
        let area = CGRect(x: 80, y: 60, width: 300, height: 200)
        model.expand(to: area, shift: CGVector(dx: 20, dy: 15))
        #expect(model.shapes == [arrow.moved(by: CGVector(dx: 20, dy: 15))])
        #expect(model.crop == nil && model.expansion == area)
        model.undo()
        #expect(model.shapes == [arrow] && model.crop == CGRect(x: 0, y: 0, width: 40, height: 40) && model.expansion == nil)
        model.redo()
        #expect(model.expansion == area)
    }

    @Test func theExpandFrameGrowsOrShrinksAndMovesButStaysOnTheScreen() {
        let image = CGRect(x: 0, y: 0, width: 100, height: 80)
        let screen = CGRect(x: -200, y: -50, width: 1000, height: 600)
        // Dragged inward: smaller than the screenshot is fine.
        #expect(ExpandGeometry.resized(image, edges: (false, false, true, true), to: CGPoint(x: 50, y: 40), screen: screen)
                == CGRect(x: 0, y: 0, width: 50, height: 40))
        // Dragged far out: the top-left stops at the screen's edge, on whole pixels.
        let out = ExpandGeometry.resized(image, edges: (true, true, false, false), to: CGPoint(x: -900.4, y: -10.6), screen: screen)
        #expect(out == CGRect(x: -200, y: -11, width: 300, height: 91))
        // Past the opposite side the frame flips instead of collapsing.
        let flipped = ExpandGeometry.resized(image, edges: (false, false, true, false), to: CGPoint(x: -30, y: 0), screen: screen)
        #expect(flipped == CGRect(x: -30, y: 0, width: 30, height: 80))
        // Moving stops at the screen's edge.
        #expect(ExpandGeometry.moved(image, by: CGVector(dx: 5000, dy: -7.6), screen: screen)
                == CGRect(x: 700, y: -8, width: 100, height: 80))
    }

    @Test func cancelLiveLeavesNoTrace() {
        var model = EditorModel()
        let a = Annotation(kind: .text(origin: .zero, string: ""), color: red, size: .small)
        model.preview { $0.append(a) }
        model.selection = [a.id]
        model.cancelLive()
        #expect(model.shapes.isEmpty && !model.canUndo && model.selection.isEmpty)
    }

    @Test func marqueeSelectsTouchedShapesAndGroupEditsAreOneStep() {
        var model = EditorModel()
        let a = Annotation(kind: .rectangle(CGRect(x: 0, y: 0, width: 10, height: 10)), color: red, size: .small)
        let b = Annotation(kind: .rectangle(CGRect(x: 50, y: 50, width: 10, height: 10)), color: red, size: .small)
        let c = Annotation(kind: .rectangle(CGRect(x: 200, y: 200, width: 10, height: 10)), color: red, size: .small)
        model.commit { $0 += [a, b, c] }
        model.selection = model.shapes(in: CGRect(x: -5, y: -5, width: 70, height: 70), renderer: renderer)
        #expect(model.selection == [a.id, b.id])
        #expect(model.selected == nil, "no single selection for handles")
        model.updateSelection { $0.color = RGBA(0, 0, 1) }
        #expect(model.shapes.filter { $0.color == RGBA(0, 0, 1) }.count == 2)
        model.undo()
        #expect(model.shapes.allSatisfy { $0.color == red })
        model.delete(model.selection)
        #expect(model.shapes.map(\.id) == [c.id] && model.selection.isEmpty)
    }

    @Test func clearAllIsOneUndoStep() {
        var model = EditorModel()
        let a = Annotation(kind: .rectangle(CGRect(x: 0, y: 0, width: 10, height: 10)), color: red, size: .small)
        model.commit { $0 += [a, a.moved(by: CGVector(dx: 5, dy: 5))] }
        model.clearAll()
        #expect(model.shapes.isEmpty)
        model.undo()
        #expect(model.shapes.count == 2)
    }

    @Test func cropIsUndoableAndCutsTheFlattenedImage() {
        var model = EditorModel()
        model.setCrop(CGRect(x: 10, y: 20, width: 50, height: 30))
        #expect(model.crop == CGRect(x: 10, y: 20, width: 50, height: 30))
        let out = renderer.flatten([], original: blank(), crop: model.crop)!
        #expect(out.width == 50 && out.height == 30)
        model.undo()
        #expect(model.crop == nil)
    }

    @Test func solidFillHidesTheAreaCompletely() {
        let solid = Annotation(kind: .solid(CGRect(x: 10, y: 10, width: 40, height: 20)), color: RGBA(0, 0, 0), size: .medium)
        let out = renderer.flatten([solid], original: blank(gray: 0.9))!
        #expect(pixel(out, 12, 12) == (0, 0, 0) && pixel(out, 49, 29) == (0, 0, 0))
        #expect(pixel(out, 52, 32).r > 200)
    }

    @Test func duplicateNudgeAndPasteMakeNewSelectedShapes() {
        var model = EditorModel()
        let a = Annotation(kind: .rectangle(CGRect(x: 0, y: 0, width: 10, height: 10)), color: red, size: .small)
        model.commit { $0.append(a) }
        model.selection = [a.id]
        model.duplicateSelection(offset: CGVector(dx: 20, dy: 20))
        #expect(model.shapes.count == 2 && !model.selection.contains(a.id))
        model.nudgeSelection(by: CGVector(dx: 1, dy: 0))
        #expect(model.selectedShapes.first?.kind == .rectangle(CGRect(x: 21, y: 20, width: 10, height: 10)))
        model.insert([a])
        #expect(model.shapes.count == 3 && Set(model.shapes.map(\.id)).count == 3)
    }

    private func rectModel(_ r: CGRect) -> (EditorModel, Annotation) {
        var model = EditorModel()
        let a = Annotation(kind: .rectangle(r), color: red, size: .small)
        model.commit { $0.append(a) }
        model.selection = [a.id]
        return (model, a)
    }

    @Test func nudgesAreClampedToTheCanvasLimit() {
        let limit = renderer.canvasLimit(imageSize: CGSize(width: 200, height: 120))
        var (model, _) = rectModel(CGRect(x: limit.minX + 3, y: 10, width: 10, height: 10))
        model.nudgeSelection(by: CGVector(dx: -10, dy: 0), within: limit, bounds: renderer.bounds)
        let bounds = renderer.bounds(model.selectedShapes[0])
        #expect(abs(bounds.minX - limit.minX) < 0.001)
        let before = model.shapes
        model.nudgeSelection(by: CGVector(dx: -1, dy: 0), within: limit, bounds: renderer.bounds)
        #expect(model.shapes == before)
        model.nudgeSelection(by: CGVector(dx: 5, dy: 0), within: limit, bounds: renderer.bounds)
        #expect(model.selectedShapes[0] != before[0])
    }

    @Test func aRunOfNudgesIsOneUndoStep() {
        var (model, a) = rectModel(CGRect(x: 0, y: 0, width: 10, height: 10))
        for _ in 0..<3 { model.nudgeSelection(by: CGVector(dx: 1, dy: 0)) }
        #expect(model.selectedShapes[0].kind == .rectangle(CGRect(x: 3, y: 0, width: 10, height: 10)))
        model.undo()
        #expect(model.shapes == [a])
        model.redo()
        model.update(a.id) { $0.size = .large }
        model.nudgeSelection(by: CGVector(dx: 1, dy: 0))
        model.undo()
        #expect(model.selectedShapes[0].kind == .rectangle(CGRect(x: 3, y: 0, width: 10, height: 10)))
    }

    @Test func duplicateOffsetsAndGivesCopiesNewIds() {
        var (model, a) = rectModel(CGRect(x: 0, y: 0, width: 10, height: 10))
        model.duplicateSelection(offset: CGVector(dx: 10, dy: 10))
        #expect(model.shapes.count == 2 && model.shapes[0] == a)
        #expect(model.selection == [model.shapes[1].id] && model.shapes[1].id != a.id)
        #expect(model.shapes[1].kind == .rectangle(CGRect(x: 10, y: 10, width: 10, height: 10)))
    }

    @Test func documentKeepsCrop() throws {
        let doc = AnnotationDocument(scale: 2, shapes: [], crop: CGRect(x: 1, y: 2, width: 3, height: 4))
        #expect(try AnnotationDocument.decode(doc.encoded(), fallbackScale: 1).crop == doc.crop)
    }

    // MARK: Canvas past the image

    @Test func shapesInsideKeepTheCanvasAtImageSize() {
        let arrow = Annotation(kind: .arrow(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 100, y: 60)), color: red, size: .medium)
        let r = renderer.canvasRect(imageSize: CGSize(width: 200, height: 120), shapes: [arrow], bounds: renderer.bounds)
        #expect(r == CGRect(x: 0, y: 0, width: 200, height: 120))
    }

    @Test func arrowFromOutsideEnlargesTheImageWithTheEdgeColour() {
        // From 60 px left of the image into it: the result grows to the left and keeps the image in place.
        let arrow = Annotation(kind: .arrow(from: CGPoint(x: -60, y: 60), to: CGPoint(x: 100, y: 60)), color: red, size: .medium)
        let canvas = renderer.canvasRect(imageSize: CGSize(width: 200, height: 120), shapes: [arrow], bounds: renderer.bounds)
        #expect(canvas.minX < -60 && canvas.minY == 0 && canvas.maxX == 200 && canvas.maxY == 120)
        let out = renderer.flatten([arrow], original: blank(gray: 0.5))!
        #expect(out.width == Int(canvas.width) && out.height == 120)
        let dx = Int(-canvas.minX)
        #expect(pixel(out, 2, 60) == pixel(blank(gray: 0.5), 2, 60), "added area has the edge colour")
        #expect(pixel(out, dx + 150, 10) == pixel(blank(gray: 0.5), 150, 10), "image is not moved inside")
        #expect(pixel(out, dx - 40, 60).r > 200 && pixel(out, dx - 40, 60).g < 60, "arrow is drawn outside the image")
    }

    @Test func pixelateNeverEnlargesTheCanvas() {
        let px = Annotation(kind: .pixelate(CGRect(x: -50, y: -50, width: 100, height: 100)), color: red, size: .medium)
        let r = renderer.canvasRect(imageSize: CGSize(width: 200, height: 120), shapes: [px], bounds: renderer.bounds)
        #expect(r == CGRect(x: 0, y: 0, width: 200, height: 120))
    }

    @Test func cropWorksOnTheEnlargedCanvas() {
        let solid = Annotation(kind: .solid(CGRect(x: -40, y: 0, width: 30, height: 30)), color: red, size: .medium)
        let out = renderer.flatten([solid], original: blank(), crop: CGRect(x: -40, y: 0, width: 30, height: 30))!
        #expect(out.width == 30 && out.height == 30)
        #expect(pixel(out, 15, 15).r > 200 && pixel(out, 15, 15).g < 60)
    }

    @Test func edgeColourIsTheMostCommonBorderColourNotTheAverage() {
        // A grey image with a white line touching the left edge: the fill must be the grey.
        let ctx = CGContext(data: nil, width: 100, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 60))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 20, width: 100, height: 10))
        let c = AnnotationRenderer.edgeColor(ctx.makeImage()!).components!
        #expect(abs(c[0] - 0.1) < 0.01 && abs(c[1] - 0.1) < 0.01 && abs(c[2] - 0.1) < 0.01)
    }

    @Test func finishedImagesHaveTransparentRoundedCorners() {
        let out = renderer.flatten([], original: blank(gray: 1))!
        #expect(alpha(out, 0, 0) == 0 && alpha(out, 199, 119) == 0, "corners are cut")
        #expect(alpha(out, 100, 0) == 255 && alpha(out, 0, 60) == 255, "edges stay")
        let cut = renderer.flatten([], original: blank(gray: 1), crop: CGRect(x: 50, y: 30, width: 60, height: 40))!
        #expect(alpha(cut, 0, 0) == 0 && alpha(cut, 30, 20) == 255, "a crop is rounded too")
    }

    // MARK: Text tail

    @Test func textTailExtendsBoundsAndMovesWithTheText() {
        var t = Annotation(kind: .text(origin: CGPoint(x: 40, y: 40), string: "Hi"), color: red, size: .medium)
        let box = renderer.textBackgroundRect(t)!
        t.tail = CGPoint(x: box.midX, y: box.maxY + 60)
        #expect(renderer.bounds(t).maxY >= box.maxY + 60)
        let moved = t.moved(by: CGVector(dx: 5, dy: 7))
        #expect(moved.tail == CGPoint(x: box.midX + 5, y: box.maxY + 67))
    }

    @Test func tailIsDrawnTowardsItsTipAndNotForATipInside() {
        let box = CGRect(x: 0, y: 0, width: 100, height: 40)
        #expect(renderer.tailPath(box: box, tip: CGPoint(x: 50, y: 20)) == nil)
        // The rounded end lands on the tip (path bounds, not control points).
        let below = renderer.tailPath(box: box, tip: CGPoint(x: 50, y: 100))!.boundingBoxOfPath
        #expect(abs(below.maxY - 100) < 1, "reaches the tip: \(below.maxY)")
        #expect(below.minY >= 0 && below.minY < 40, "starts inside the background")
        let right = renderer.tailPath(box: box, tip: CGPoint(x: 200, y: 10))!.boundingBoxOfPath
        #expect(abs(right.maxX - 200) < 1 && right.minX < 100)
    }

    @Test func tailBaseStaysInsideTheBackground() {
        let box = CGRect(x: 0, y: 0, width: 100, height: 40)
        let tail = renderer.tailPath(box: box, tip: CGPoint(x: 50, y: 120), base: CGPoint(x: 95, y: 20))!.boundingBoxOfPath
        #expect(tail.maxX <= 100.5, "base corners do not stick out of the background")
    }

    @Test func documentsWithoutTailsStillDecode() throws {
        let t = Annotation(kind: .text(origin: .zero, string: "x"), color: red, size: .small)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as! [String: Any]
        json.removeValue(forKey: "tail")
        let back = try JSONDecoder().decode(Annotation.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(back.tail == nil && back.kind == t.kind)
    }

    // MARK: Colours

    @Test func hexRoundTripsAndPaletteIsComplete() {
        #expect(RGBA(hex: "#1E90FF")?.hex == "#1E90FF")
        #expect(RGBA(hex: "zz") == nil)
        #expect(RGBA.extendedPalette.count == 24)
    }

    @Test func pixelReadsTheColourAtATopLeftPoint() {
        let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        // CG draws y-up: the top row is y = 3.
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 3, width: 4, height: 1))
        let image = ctx.makeImage()!
        #expect(RGBA.pixel(image, at: CGPoint(x: 1, y: 0))?.hex == "#FF0000")
        #expect(RGBA.pixel(image, at: CGPoint(x: 1, y: 3))?.hex == "#0000FF")
        #expect(RGBA.pixel(image, at: CGPoint(x: 9, y: 0)) == nil)
    }

    private func alpha(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return Int(ctx.data!.assumingMemoryBound(to: UInt8.self)[3])
    }

    // MARK: Highlighter

    private func marker(_ a: CGPoint, _ b: CGPoint, _ color: RGBA) -> Annotation {
        Annotation(kind: .marker(points: [a, b]), color: color, size: .medium)
    }

    // Strokes are 32 px wide here; all of them stay inside the image so the canvas is not enlarged.

    @Test func crossingHighlighterStrokesOfOneColourAreNoDarkerWhereTheyCross() {
        let yellow = RGBA(1, 0.85, 0)
        let across = marker(CGPoint(x: 40, y: 100), CGPoint(x: 260, y: 100), yellow)
        let down = marker(CGPoint(x: 150, y: 30), CGPoint(x: 150, y: 170), yellow)
        let out = renderer.flatten([across, down], original: blank(300, 200))!
        #expect(out.width == 300 && out.height == 200)
        #expect(pixel(out, 150, 100) == pixel(out, 60, 100), "the crossing looks like the stroke alone")
        #expect(pixel(out, 60, 100) != pixel(blank(300, 200), 60, 100), "the stroke is drawn")
    }

    @Test func highlighterStrokesOfDifferentColoursStillMix() {
        let across = marker(CGPoint(x: 40, y: 100), CGPoint(x: 260, y: 100), RGBA(1, 0.85, 0))
        let down = marker(CGPoint(x: 150, y: 30), CGPoint(x: 150, y: 170), RGBA(0, 0.6, 1))
        let out = renderer.flatten([across, down], original: blank(300, 200))!
        #expect(pixel(out, 150, 100) != pixel(out, 60, 100))
        #expect(pixel(out, 150, 100) != pixel(out, 150, 50))
    }

    @Test func highlighterLiesUnderShapesDrawnBeforeIt() {
        let rect = Annotation(kind: .rectangle(CGRect(x: 40, y: 40, width: 200, height: 100)), color: red, size: .medium)
        let over = marker(CGPoint(x: 40, y: 40), CGPoint(x: 260, y: 40), RGBA(0, 0.6, 1))
        let out = renderer.flatten([rect, over], original: blank(300, 200))!
        let alone = renderer.flatten([rect], original: blank(300, 200))!
        #expect(pixel(alone, 140, 40).r > 200, "the outline is there")
        #expect(pixel(out, 140, 40) == pixel(alone, 140, 40), "the outline stays untinted")
        #expect(pixel(out, 140, 25) != pixel(alone, 140, 25), "the highlight is drawn beside it")
    }
}

@Suite struct ArrowBendTests {
    let from = CGPoint(x: 0, y: 0), to = CGPoint(x: 100, y: 0)

    @Test func oldArrowsWithoutBendDecodeStraight() throws {
        var a = Annotation(kind: .arrow(from: from, to: to), color: RGBA(1, 0, 0), size: .medium)
        let json = String(data: try JSONEncoder().encode(a), encoding: .utf8)!
        #expect(!json.contains("bend"))
        a = try JSONDecoder().decode(Annotation.self, from: Data(json.utf8))
        #expect(a.bend == nil)
        #expect(AnnotationRenderer(scale: 1).arrowShaft(a) == [from, to])
    }

    @Test func handleFollowsTheBendAndDraggingItBackStraightens() {
        var a = Annotation(kind: .arrow(from: from, to: to), color: RGBA(1, 0, 0), size: .medium)
        a.bend = AnnotationRenderer.bend(from: from, to: to, through: CGPoint(x: 50, y: 20), straightWithin: 2)
        let h = AnnotationRenderer.bendHandle(a)
        #expect(abs(h.x - 50) < 0.001 && abs(h.y - 20) < 0.001)
        // The curve passes through the handle.
        let mid = AnnotationRenderer(scale: 1).arrowShaft(a)[16]
        #expect(abs(mid.y - 20) < 0.001)
        #expect(AnnotationRenderer.bend(from: from, to: to, through: CGPoint(x: 50, y: 1), straightWithin: 2) == 0)
    }

    @Test func bendSurvivesMovingAnEnd() {
        var a = Annotation(kind: .arrow(from: from, to: to), color: RGBA(1, 0, 0), size: .medium)
        a.bend = 0.4
        a.kind = .arrow(from: from, to: CGPoint(x: 200, y: 0))
        #expect(abs(AnnotationRenderer.bendHandle(a).y - 40) < 0.001)
    }

    @Test func bentArrowIsPickedOnItsCurveNotOnTheChord() {
        var a = Annotation(kind: .arrow(from: from, to: to), color: RGBA(1, 0, 0), size: .small)
        a.bend = 0.8
        let r = AnnotationRenderer(scale: 1)
        #expect(r.hitTest(a, at: CGPoint(x: 50, y: 40)))
        #expect(!r.hitTest(a, at: CGPoint(x: 50, y: 0)))
    }
}
