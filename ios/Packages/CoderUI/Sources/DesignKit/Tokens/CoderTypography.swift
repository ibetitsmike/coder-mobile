import CoreText
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Registers the bundled fonts. Call once at launch, before any view renders.
public enum CoderFonts {
    private static let registered: Bool = {
        guard let directory = Bundle.module.url(forResource: "Fonts", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return false }
        for file in files where ["ttf", "otf"].contains(file.pathExtension) {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
        return true
    }()

    @discardableResult
    public static func register() -> Bool { registered }

    #if canImport(UIKit)
    /// Large navigation titles in the `title` style (docs/09, `k-title`):
    /// SwiftUI has no modifier for the bar's own title font. Call after
    /// `register()`.
    @MainActor
    public static func styleNavigationTitles() {
        guard let font = CoderTextStyle.title.uiFont else { return }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: font]
    }
    #endif

    /// The font file of `face`, for a web view that cannot see the fonts
    /// registered in the app's process.
    public static func fileURL(_ face: Face) -> URL? {
        ["ttf", "otf"].lazy.compactMap { Bundle.module.url(forResource: face.rawValue, withExtension: $0, subdirectory: "Fonts") }.first
    }

    /// PostScript names of the faces the design names. Render with `name`,
    /// which falls back when a brand font is not bundled.
    public enum Face: String, CaseIterable, Sendable {
        case display = "LayGrotesk-Medium"
        case uiRegular = "Geist-Regular"
        case uiMedium = "Geist-Medium"
        case uiSemibold = "Geist-SemiBold"
        case labelRegular = "FTSystemMono-Regular"
        case labelMedium = "FTSystemMono-Medium"
        case codeRegular = "GeistMono-Regular"
        case codeMedium = "GeistMono-Medium"

        /// The PostScript name to render with. The brand fonts are
        /// commercial and absent from public checkouts, so each falls back
        /// to its Geist counterpart (DECISIONS Q8).
        public var name: String { CoderFonts.resolvedNames[self] ?? rawValue }

        var fallback: Face? {
            switch self {
            case .display: .uiMedium
            case .labelRegular: .codeRegular
            case .labelMedium: .codeMedium
            case .uiRegular, .uiMedium, .uiSemibold, .codeRegular, .codeMedium: nil
            }
        }
    }

    static let resolvedNames: [Face: String] = Dictionary(uniqueKeysWithValues: Face.allCases.map { face in
        let used = fileURL(face) == nil ? face.fallback ?? face : face
        return (face, used.rawValue)
    })
}

/// Text styles from docs/09, Typography. Each scales with Dynamic Type
/// relative to a system text style.
public enum CoderTextStyle: CaseIterable, Sendable {
    case display
    case title
    case heading
    case rowTitle
    case body
    case callout
    case caption
    case label
    case meta
    case code
    /// Hosts and other identifiers used as a row title (`k-row-title` in `--k-code`).
    case codeTitle
    case codeBlock
    /// Markdown code blocks: Geist Mono 12/20 (`ChatElements/Response.tsx:152-157`).
    case markdownCode

    public struct Spec: Sendable {
        public var face: CoderFonts.Face
        public var size: CGFloat
        public var relativeTo: Font.TextStyle
        /// CSS line height multiple, nil for the font's natural line height.
        public var lineHeight: CGFloat?
        /// Tracking in em.
        public var tracking: CGFloat
        public var uppercase: Bool
    }

    public var spec: Spec {
        switch self {
        case .display: Spec(face: .display, size: 40, relativeTo: .largeTitle, lineHeight: 1.05, tracking: 0, uppercase: false)
        case .title: Spec(face: .display, size: 32, relativeTo: .largeTitle, lineHeight: 1.1, tracking: 0, uppercase: false)
        case .heading: Spec(face: .display, size: 22, relativeTo: .title2, lineHeight: 1.15, tracking: 0, uppercase: false)
        case .rowTitle: Spec(face: .uiMedium, size: 16, relativeTo: .body, lineHeight: nil, tracking: 0, uppercase: false)
        case .body: Spec(face: .uiRegular, size: 16, relativeTo: .body, lineHeight: 1.45, tracking: 0, uppercase: false)
        case .callout: Spec(face: .uiRegular, size: 14, relativeTo: .subheadline, lineHeight: 1.4, tracking: 0, uppercase: false)
        case .caption: Spec(face: .uiRegular, size: 13, relativeTo: .footnote, lineHeight: 1.35, tracking: 0, uppercase: false)
        case .label: Spec(face: .labelMedium, size: 12, relativeTo: .caption, lineHeight: nil, tracking: 0.05, uppercase: true)
        case .meta: Spec(face: .labelRegular, size: 12, relativeTo: .caption, lineHeight: nil, tracking: -0.01, uppercase: false)
        case .code: Spec(face: .codeRegular, size: 13, relativeTo: .footnote, lineHeight: nil, tracking: 0, uppercase: false)
        case .codeTitle: Spec(face: .codeMedium, size: 16, relativeTo: .body, lineHeight: nil, tracking: 0, uppercase: false)
        case .codeBlock: Spec(face: .codeRegular, size: 12.5, relativeTo: .caption, lineHeight: 1.6, tracking: 0, uppercase: false)
        case .markdownCode: Spec(face: .codeRegular, size: 12, relativeTo: .caption, lineHeight: 20.0 / 12, tracking: 0, uppercase: false)
        }
    }

    public var font: Font {
        Font.custom(spec.face.name, size: spec.size, relativeTo: spec.relativeTo)
    }

    /// The style's font at an explicit size, still scaling with Dynamic Type.
    public func font(size: CGFloat) -> Font {
        Font.custom(spec.face.name, size: size, relativeTo: spec.relativeTo)
    }

    #if canImport(UIKit)
    /// The style's font for UIKit, scaled for the current Dynamic Type size.
    public var uiFont: UIFont? {
        guard let font = UIFont(name: spec.face.name, size: spec.size) else { return nil }
        return UIFontMetrics(forTextStyle: spec.relativeTo.uiTextStyle).scaledFont(for: font)
    }

    /// The style's font for UIKit at `dynamicTypeSize`, which a view reads
    /// from its environment.
    public func uiFont(_ dynamicTypeSize: DynamicTypeSize) -> UIFont? {
        guard let font = UIFont(name: spec.face.name, size: spec.size) else { return nil }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        return UIFontMetrics(forTextStyle: spec.relativeTo.uiTextStyle).scaledFont(for: font, compatibleWith: traits)
    }
    #endif

    /// Extra spacing between lines that turns the font's natural line height
    /// into the CSS line height, at the default size or at `size`.
    func extraLineSpacing(size: CGFloat? = nil) -> CGFloat {
        guard let multiple = spec.lineHeight else { return 0 }
        let pointSize = size ?? spec.size
        let ctFont = CTFontCreateWithName(spec.face.name as CFString, pointSize, nil)
        let natural = CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont) + CTFontGetLeading(ctFont)
        return max(0, pointSize * multiple - natural)
    }
}

#if canImport(UIKit)
private extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}
#endif

private struct CoderTextStyleModifier: ViewModifier {
    let style: CoderTextStyle
    let size: CGFloat?
    @ScaledMetric private var lineSpacing: CGFloat

    init(style: CoderTextStyle, size: CGFloat?) {
        self.style = style
        self.size = size
        _lineSpacing = ScaledMetric(wrappedValue: style.extraLineSpacing(size: size), relativeTo: style.spec.relativeTo)
    }

    func body(content: Content) -> some View {
        let pointSize = size ?? style.spec.size
        content
            .font(style.font(size: pointSize))
            .tracking(style.spec.tracking * pointSize)
            .textCase(style.spec.uppercase ? .uppercase : nil)
            .lineSpacing(lineSpacing)
    }
}

extension View {
    /// Applies a DesignKit text style: font, tracking, case and line height.
    /// `size` overrides the style's point size where a design uses the same
    /// face at another size; it still scales with Dynamic Type.
    public func coderTextStyle(_ style: CoderTextStyle, size: CGFloat? = nil) -> some View {
        modifier(CoderTextStyleModifier(style: style, size: size))
    }
}
