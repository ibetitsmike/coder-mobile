import SwiftUI
import Testing
import UIKit
@testable import DesignKit

@MainActor
@Suite("Menu row images")
struct MenuImageTests {
    @Test("A view is drawn in the requested color scheme at the requested scale")
    func renderScheme() throws {
        let swatch = Color(uiColor: .label).frame(width: 4, height: 4)
        let light = MenuImage.render(swatch, colorScheme: .light, scale: 2)
        let dark = MenuImage.render(swatch, colorScheme: .dark, scale: 2)
        #expect(try #require(light.pngData()) != (try #require(dark.pngData())))
        #expect(light.scale == 2)
    }

    @Test("A tile is kept per color scheme and scale")
    func tileCache() {
        let light = MenuImage.tileImage(name: "Dashboard", image: nil, colorScheme: .light, scale: 2)
        #expect(MenuImage.tileImage(name: "Dashboard", image: nil, colorScheme: .light, scale: 2) === light)
        #expect(MenuImage.tileImage(name: "Dashboard", image: nil, colorScheme: .dark, scale: 2) !== light)
        #expect(MenuImage.tileImage(name: "Dashboard", image: nil, colorScheme: .light, scale: 3) !== light)
    }
}
