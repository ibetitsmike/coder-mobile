#if DEBUG
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// `-CoderSeedPasteboardImage` puts a PNG alone on the clipboard at launch,
/// since `simctl pbcopy` only carries text. Paste checks use it.
enum PasteboardSeed {
    static func seedIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-CoderSeedPasteboardImage") else { return }
        UIPasteboard.general.setData(fixturePNG, forPasteboardType: "public.png")
    }

    /// The fixture as HEIC, the type a copied screenshot can carry.
    static var fixtureHEIC: Data {
        let data = NSMutableData()
        guard let image = UIImage(data: fixturePNG)?.cgImage,
              let destination = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil)
        else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : Data()
    }

    static var fixturePNG: Data {
        let size = CGSize(width: 640, height: 400)
        return UIGraphicsImageRenderer(size: size, format: .init(for: .init(displayScale: 1))).pngData { context in
            UIColor(red: 0.05, green: 0.07, blue: 0.1, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.27, green: 0.55, blue: 1, alpha: 1).setFill()
            context.fill(CGRect(x: 40, y: 40, width: 560, height: 12))
            let text = "Pasted image fixture" as NSString
            text.draw(at: CGPoint(x: 40, y: 180), withAttributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 36, weight: .medium),
                .foregroundColor: UIColor.white,
            ])
        }
    }
}
#endif
