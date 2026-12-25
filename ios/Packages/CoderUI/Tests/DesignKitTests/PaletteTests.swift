import SwiftUI
import Testing
@testable import DesignKit

/// DECISIONS.md O1: the palette is the web's two themes, and the merged pull
/// request color is the only purple left.
@Suite("Palette")
struct PaletteTests {
    @Test("No token other than gitMergedBright has a purple hue", arguments: [ColorScheme.dark, .light])
    func noPurple(scheme: ColorScheme) {
        let purple = CoderColor.all.filter { name, color in
            name != "gitMergedBright" && isPurple(color.resolve(in: .init(scheme)))
        }
        #expect(purple.map(\.name) == [])
    }

    @Test("The purple check recognizes the merged color and the old accents")
    func checkWorks() {
        #expect(isPurple(CoderColor.gitMergedBright.resolve(in: .init(.dark))))
        #expect(isPurple(Color(red: 117 / 255, green: 17 / 255, blue: 226 / 255).resolve(in: .init(.dark))))
        #expect(isPurple(Color(red: 188 / 255, green: 124 / 255, blue: 255 / 255).resolve(in: .init(.dark))))
        #expect(!isPurple(CoderColor.contentLink.resolve(in: .init(.dark))))
        #expect(!isPurple(CoderColor.surfacePrimary.resolve(in: .init(.dark))))
    }

    @Test("Each theme has its own surface and text colors")
    func followsScheme() {
        #expect(CoderColor.surfacePrimary.resolve(in: .init(.light)).red > 0.99)
        #expect(CoderColor.surfacePrimary.resolve(in: .init(.dark)).red < 0.05)
        #expect(CoderColor.contentPrimary.resolve(in: .init(.light)).red < 0.05)
        #expect(CoderColor.contentPrimary.resolve(in: .init(.dark)).red > 0.99)
    }

    /// A hue between blue-violet and magenta with visible saturation. The
    /// zinc grays are slightly blue (hue 240) but almost unsaturated.
    private func isPurple(_ color: Color.Resolved) -> Bool {
        let r = Double(color.red), g = Double(color.green), b = Double(color.blue)
        let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
        guard delta > 0.08 else { return false }
        var hue: Double
        if maxC == r {
            hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6)
        } else if maxC == g {
            hue = 60 * ((b - r) / delta + 2)
        } else {
            hue = 60 * ((r - g) / delta + 4)
        }
        if hue < 0 { hue += 360 }
        return hue >= 250 && hue <= 330
    }
}

extension EnvironmentValues {
    init(_ scheme: ColorScheme) {
        self.init()
        colorScheme = scheme
    }
}
