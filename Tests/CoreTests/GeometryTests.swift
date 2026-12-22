import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore
import Testing

@Suite("Coordinates")
struct GeometryTests {
    /// To the left of the main display and a little lower, at 1x.
    let left = DisplayGeometry(id: 2, frame: CGRect(x: -1920, y: -180, width: 1920, height: 1080), scale: 1)

    @Test("1: a point in the top left of a 2x display maps to the right pixel")
    func topLeftOfRetina() {
        // Ten points from the left and ten from the top; the origin is at the bottom left.
        #expect(retina.pixel(fromGlobal: CGPoint(x: 10, y: 890)) == CGPoint(x: 20, y: 20))
        #expect(retina.pixel(fromGlobal: CGPoint(x: 0, y: 900)) == .zero)
        #expect(retina.pixel(fromGlobal: CGPoint(x: 1440, y: 0)) == CGPoint(x: 2880, y: 1800))
    }

    @Test("2: the same on a second display with negative coordinates and another scale")
    func secondDisplay() {
        #expect(left.pixel(fromGlobal: CGPoint(x: -1910, y: 890)) == CGPoint(x: 10, y: 10))
        let box = CGRect(x: -1920, y: -180, width: 100, height: 50)
        #expect(left.pixels(fromGlobal: box) == CGRect(x: 0, y: 1030, width: 100, height: 50))
    }

    @Test("3: points to pixels and back returns the original rectangle", arguments: [1.0, 1.5, 2.0, 3.0])
    func roundTrip(scale: Double) {
        let display = DisplayGeometry(
            id: 3, frame: CGRect(x: -500, y: 300, width: 1728, height: 1117), scale: scale)
        let original = CGRect(x: -321.5, y: 412.25, width: 640.5, height: 99.75)
        let back = display.global(fromPixels: display.pixels(fromGlobal: original))
        #expect(abs(back.minX - original.minX) < 0.001)
        #expect(abs(back.minY - original.minY) < 0.001)
        #expect(abs(back.width - original.width) < 0.001)
        #expect(abs(back.height - original.height) < 0.001)
    }

    @Test("a selection across two displays gives one region for each")
    func acrossDisplays() {
        let regions = SelectionPlanner.regions(
            for: CGRect(x: -100, y: 100, width: 300, height: 200), on: [retina, left])
        #expect(regions.count == 2)
        #expect(regions.first?.pixels == CGRect(x: 0, y: 1200, width: 400, height: 400))
        #expect(regions.last?.pixels == CGRect(x: 1820, y: 600, width: 100, height: 200))
    }

    @Test("a selection dragged up and left still works, and stays inside the display")
    func negativeSizeAndClipping() {
        let regions = SelectionPlanner.regions(
            for: CGRect(x: 100, y: 1000, width: -300, height: -200), on: [retina])
        #expect(regions.first?.pixels == CGRect(x: 0, y: 0, width: 200, height: 200))
    }

    @Test("a stray click selects nothing")
    func strayClick() {
        #expect(SelectionPlanner.regions(for: CGRect(x: 10, y: 10, width: 2, height: 200), on: [retina]).isEmpty)
        #expect(SelectionPlanner.regions(for: CGRect(x: 9000, y: 10, width: 50, height: 50), on: [retina]).isEmpty)
    }

    @Test("half points become whole pixels that cover the selection")
    func wholePixels() {
        let odd = DisplayGeometry(id: 4, frame: CGRect(x: 0, y: 0, width: 1000, height: 1000), scale: 1)
        let region = SelectionPlanner.regions(for: CGRect(x: 10.4, y: 10.4, width: 20, height: 20), on: [odd])
        #expect(region.first?.pixels == CGRect(x: 10, y: 969, width: 21, height: 21))
    }

    @Test("a box in a cropped picture lands where it was on the screen")
    func croppedPlacement() throws {
        let whole = picture(width: 2880, height: 1800)
        let crop = try #require(whole.cropped(to: CGRect(x: 200, y: 100, width: 400, height: 300)))
        #expect(crop.size == CGSize(width: 400, height: 300))
        #expect(
            crop.placement.local(CGRect(x: 20, y: 40, width: 60, height: 20))
                == CGRect(x: 110, y: 70, width: 30, height: 10))
        let again = try #require(crop.cropped(to: CGRect(x: 10, y: 10, width: 50, height: 50)))
        #expect(again.placement.origin == CGPoint(x: 210, y: 110))
    }

    @Test("solid black is recognised as protected content")
    func solidBlack() {
        #expect(picture(color: .black).isSolidBlack)
        #expect(!picture(color: PixelColor(red: 0.05, green: 0.05, blue: 0.05)).isSolidBlack)
    }

    @Test("small text is enlarged before reading, unless the picture would get too big")
    func enlarging() {
        #expect(OCRScaling.factor(lineHeights: [12, 14, 40], imageSize: CGSize(width: 800, height: 600)) == 2)
        #expect(OCRScaling.factor(lineHeights: [26, 30], imageSize: CGSize(width: 800, height: 600)) == 1)
        #expect(OCRScaling.factor(lineHeights: [12], imageSize: CGSize(width: 6016, height: 3384)) == 1)
        #expect(OCRScaling.factor(lineHeights: [], imageSize: .zero) == 1)
    }
}
