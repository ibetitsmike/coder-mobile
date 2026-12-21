import CoreGraphics
import Testing
@testable import ConversationFeature

@Suite("Image layouts")
struct ImageLayoutTests {
    private let grid = ImageGridLayout()

    @Test("Two images sit side by side as equal squares")
    func twoImages() {
        let frames = grid.tileFrames(count: 2, width: 202)
        #expect(frames == [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 102, y: 0, width: 100, height: 100)])
    }

    @Test("Three images are one large tile and two stacked squares")
    func threeImages() {
        let frames = grid.tileFrames(count: 3, width: 302)
        #expect(frames == [
            CGRect(x: 0, y: 0, width: 200, height: 202),
            CGRect(x: 202, y: 0, width: 100, height: 100),
            CGRect(x: 202, y: 102, width: 100, height: 100),
        ])
    }

    @Test("Four or more images show four squares in two columns")
    func manyImages() {
        let frames = grid.tileFrames(count: 6, width: 202)
        #expect(frames.count == 4)
        #expect(frames.last == CGRect(x: 102, y: 102, width: 100, height: 100))
    }

    @Test("A portrait screenshot is at least 45 percent of the column and cropped to the cap")
    func portraitScreenshot() {
        let frame = SingleImageFrame(naturalSize: CGSize(width: 393, height: 852), maxHeight: 200)
        let size = frame.frameSize(column: 300)
        #expect(size.width == 135)
        #expect(size.height == 200)
    }

    @Test("A small image keeps its own size")
    func smallImage() {
        let frame = SingleImageFrame(naturalSize: CGSize(width: 60, height: 60), maxHeight: 200)
        #expect(frame.frameSize(column: 300) == CGSize(width: 60, height: 60))
    }

    @Test("A wide image fits the height cap and never exceeds the column")
    func wideImage() {
        let frame = SingleImageFrame(naturalSize: CGSize(width: 1600, height: 400), maxHeight: 200)
        #expect(frame.frameSize(column: 300) == CGSize(width: 300, height: 75))
    }
}
