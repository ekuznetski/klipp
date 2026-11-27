import CoreGraphics
import Testing
@testable import KlippCore

struct CaptureGeometryTests {
    @Test func windowOnPrimaryScreen() {
        let r = CaptureGeometry.localRect(fromGlobalTopLeft: CGRect(x: 100, y: 50, width: 300, height: 200),
                                          screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
                                          primaryScreenHeight: 1440)
        #expect(r == CGRect(x: 100, y: 50, width: 300, height: 200))
    }

    @Test func windowOnSecondaryScreenOffsetDown() {
        // Laptop screen to the right of a 1440-pt primary, its top 323 pt below the primary's top.
        let screen = CGRect(x: 5120, y: 0, width: 1728, height: 1117)
        let r = CaptureGeometry.localRect(fromGlobalTopLeft: CGRect(x: 5200, y: 400, width: 100, height: 100),
                                          screenFrame: screen, primaryScreenHeight: 1440)
        #expect(r == CGRect(x: 80, y: 77, width: 100, height: 100))
    }

    @Test func retinaSelectionMapsToDoublePixels() {
        let p = CaptureGeometry.pixelRect(forSelection: CGRect(x: 10, y: 20, width: 100, height: 50),
                                          screenSize: CGSize(width: 1728, height: 1117),
                                          imageSize: CGSize(width: 3456, height: 2234))
        #expect(p == CGRect(x: 20, y: 40, width: 200, height: 100))
    }

    @Test func fractionalSelectionRoundsOutwardAndClamps() {
        let p = CaptureGeometry.pixelRect(forSelection: CGRect(x: 10.3, y: -5, width: 20.2, height: 2000),
                                          screenSize: CGSize(width: 100, height: 100),
                                          imageSize: CGSize(width: 100, height: 100))
        #expect(p == CGRect(x: 10, y: 0, width: 21, height: 100))
    }

    @Test func dragRectIsNormalizedAndClamped() {
        let r = CaptureGeometry.dragRect(from: CGPoint(x: 50, y: 50), to: CGPoint(x: -20, y: 300),
                                         bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
        #expect(r == CGRect(x: 0, y: 50, width: 50, height: 150))
    }
}
