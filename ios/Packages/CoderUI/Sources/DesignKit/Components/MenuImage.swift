import SwiftUI
import UIKit

/// Images for system menu rows, which take one image each and draw no
/// custom views.
@MainActor
public enum MenuImage {
    private struct Key: Hashable {
        var letter: String
        var image: ObjectIdentifier?
        var colorScheme: ColorScheme
        var scale: CGFloat
    }

    private static var tiles: [Key: UIImage] = [:]

    /// A view drawn once, in colors for `colorScheme`; a menu row shows it
    /// as is, without tinting.
    public static func render(_ view: some View, colorScheme: ColorScheme, scale: CGFloat) -> UIImage {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, colorScheme))
        renderer.scale = scale
        return (renderer.uiImage ?? UIImage()).withRenderingMode(.alwaysOriginal)
    }

    /// A project's or organization's tile: its icon, else its letter.
    public static func tile(name: String, image: UIImage?, colorScheme: ColorScheme, scale: CGFloat) -> Image {
        Image(uiImage: tileImage(name: name, image: image, colorScheme: colorScheme, scale: scale))
    }

    static func tileImage(name: String, image: UIImage?, colorScheme: ColorScheme, scale: CGFloat) -> UIImage {
        let key = Key(
            letter: name.first.map { String($0).uppercased() } ?? "?",
            image: image.map(ObjectIdentifier.init),
            colorScheme: colorScheme,
            scale: scale
        )
        if let cached = tiles[key] { return cached }
        let rendered = render(ProjectTile(name: name, image: image, size: 22), colorScheme: colorScheme, scale: scale)
        tiles[key] = rendered
        return rendered
    }
}
