@testable import DesignKit
import SwiftUI
import Testing
import UIKit

/// A card that fills a List row keeps its whole border: the row clips its
/// content to a shape whose corners are rounder than `cardRadius` on large
/// iPhones, and nearly a capsule on a short row.
@MainActor
@Suite(.serialized)
struct CardChromeTests {
    static let fill = Color(white: 0.3)
    static let border = Color(red: 1, green: 0, blue: 0)

    /// The card as `BuildFailedAlert` drew it before `cardChrome`.
    struct FixedRadiusCard: ViewModifier {
        func body(content: Content) -> some View {
            content
                .background(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).fill(CardChromeTests.fill))
                .overlay(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).strokeBorder(CardChromeTests.border))
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
    }

    private func render(lines: Int, size: DynamicTypeSize, card: some ViewModifier) async throws -> UIImage {
        let text = (1...lines).map { "Line \($0) of the build error" }.joined(separator: "\n")
        let list = List {
            Section {
                Text(verbatim: text)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(card)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.black)
        .environment(\.dynamicTypeSize, size)
        let window = cardWindow()
        window.rootViewController = UIHostingController(rootView: list)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<5 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        // Without a scene the window is never on screen, so draw its layers.
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
            window.layer.render(in: context.cgContext)
        }
    }

    /// Scanlines of the card whose leftmost or rightmost painted pixel is the
    /// fill rather than the border: there the row's clip cut the border.
    private func cutScanlines(_ image: UIImage) throws -> Int {
        let cgImage = try #require(image.cgImage)
        let width = cgImage.width, height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int) {
            let index = (y * width + x) * 4
            return (Int(pixels[index]), Int(pixels[index + 1]))
        }
        func isPainted(_ x: Int, _ y: Int) -> Bool { max(pixel(x, y).r, pixel(x, y).g) > 40 }
        func isBorder(_ x: Int, _ y: Int) -> Bool { pixel(x, y).r > pixel(x, y).g + 25 }
        let rows = (0..<height).filter { y in (0..<width).contains { isBorder($0, y) } }
        let cardRows = try #require(rows.first)...(try #require(rows.last))
        var cut = 0
        for y in cardRows.dropFirst().dropLast() {
            guard let left = (0..<width).first(where: { isPainted($0, y) }),
                  let right = (0..<width).last(where: { isPainted($0, y) })
            else { continue }
            if !isBorder(left, y) || !isBorder(right, y) { cut += 1 }
        }
        return cut
    }

    @Test(arguments: [(1, DynamicTypeSize.large), (1, .xxxLarge), (4, .xxxLarge), (2, .accessibility3)])
    func borderSurvivesTheRowClip(lines: Int, size: DynamicTypeSize) async throws {
        let image = try await render(lines: lines, size: size, card: CardListRowCard())
        #expect(try cutScanlines(image) == 0)
    }

    /// The control: the fixed-radius card loses its border at the corners,
    /// so the zero above means `cardChrome` kept it.
    @Test func aFixedRadiusCardLosesItsCorners() async throws {
        let image = try await render(lines: 1, size: .xxxLarge, card: FixedRadiusCard())
        #expect(try cutScanlines(image) > 0)
    }

    struct CardListRowCard: ViewModifier {
        func body(content: Content) -> some View {
            content.cardChrome(fill: CardChromeTests.fill, border: CardChromeTests.border).cardListRow()
        }
    }
}

/// Tests run without a scene to give a window. An iPhone 17 Pro Max, where
/// the row clip is roundest.
@diagnose(DeprecatedDeclaration, as: ignored)
@MainActor
private func cardWindow() -> UIWindow {
    UIWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 956))
}

/// A hand-drawn fixed-radius border in a file that lays out zero-inset List
/// rows is the bug `cardChrome` fixes; such cards use `cardChrome` and
/// `cardListRow` instead.
@Suite struct CardChromeLintTests {
    static let packages = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func zeroInsetRowsDrawNoFixedRadiusBorder() throws {
        let border = /RoundedRectangle\(cornerRadius:[^\n]*\.strokeBorder/
        var offenders: [String] = []
        for package in ["CoderUI", "CoderFeatures"] {
            let sources = Self.packages.appending(path: "\(package)/Sources")
            let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                if text.contains(".listRowInsets(EdgeInsets())"), text.contains(border) {
                    offenders.append(file.lastPathComponent)
                }
            }
        }
        #expect(offenders.isEmpty)
    }
}
