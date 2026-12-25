import CoderModels
import SwiftUI

/// The composer's control row: controls
/// draw at 32 to 34 pt and take taps across a 44 pt square.
public enum ComposerMetrics {
    public static let roundButton: CGFloat = 34
    public static let chipHeight: CGFloat = 32
    public static let chipPadding: CGFloat = 10
    public static let contextMeter: CGFloat = 40
    public static let spacing: CGFloat = 6
    public static let rowSpacing: CGFloat = 8
    public static let chipFontSize: CGFloat = 14
    /// Round buttons, the context meter and glyphs stop growing here, so at
    /// accessibility sizes the row keeps room for the chips' text.
    public static let maxGlyphScale: CGFloat = 1.4
}

/// A rectangle grown past the view's frame, so a control drawn smaller
/// than 44 pt still takes taps across 44 pt without widening the row.
struct ComposerHitShape: Shape {
    var outset: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: -outset, dy: -max(outset, (CoderMetrics.touchTarget - rect.height) / 2)))
    }
}

/// The 34 pt round button: plus and mic on a faint fill, Send and Stop
/// white with a dark glyph.
struct ComposerRoundModifier: ViewModifier {
    var isProminent: Bool
    @ScaledMetric(relativeTo: .body) private var size = ComposerMetrics.roundButton
    @ScaledMetric(relativeTo: .body) private var glyph: CGFloat = 17

    func body(content: Content) -> some View {
        content
            .font(.system(size: min(glyph, 17 * ComposerMetrics.maxGlyphScale), weight: .semibold))
            .foregroundStyle(isProminent ? CoderColor.contentInvert : CoderColor.contentPrimary)
            .frame(width: diameter, height: diameter)
            .background(isProminent ? CoderColor.contentPrimary : CoderColor.contentPrimary.opacity(0.1), in: Circle())
            .contentShape(ComposerHitShape(outset: max((CoderMetrics.touchTarget - diameter) / 2, 0)))
            .contentShape(.hoverEffect, Circle())
    }

    private var diameter: CGFloat { min(size, ComposerMetrics.roundButton * ComposerMetrics.maxGlyphScale) }
}

extension EnvironmentValues {
    /// True on a picker's trigger while its picker is open.
    @Entry public var isSelectPresented = false
}

/// The 32 pt capsule chip. It lights up while its popover is open, so
/// the tapped control stays visible and marked.
struct ComposerChipModifier: ViewModifier {
    var isOn: Bool
    /// Two lines of content: the chip grows to fit them, with the corners
    /// of a one-line chip.
    var isStacked = false
    @Environment(\.isSelectPresented) private var isPresented
    @ScaledMetric(relativeTo: .subheadline) private var height = ComposerMetrics.chipHeight
    @ScaledMetric(relativeTo: .subheadline) private var padding = ComposerMetrics.chipPadding

    func body(content: Content) -> some View {
        content
            .font(.custom(CoderFonts.Face.uiMedium.name, size: ComposerMetrics.chipFontSize, relativeTo: .subheadline))
            .lineLimit(1)
            .foregroundStyle(isOn ? CoderColor.contentInvert : CoderColor.contentPrimary)
            .padding(.horizontal, padding)
            .padding(.vertical, isStacked ? padding / 2 : 0)
            .frame(minHeight: height, maxHeight: isStacked ? nil : height)
            .background(background, in: RoundedRectangle(cornerRadius: height / 2))
            .contentShape(ComposerHitShape(outset: 0))
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: height / 2))
    }

    private var background: Color {
        if isOn { return CoderColor.surfaceInvertPrimary }
        return CoderColor.contentPrimary.opacity(isPresented ? 0.2 : 0.08)
    }
}

extension View {
    /// Draws a composer round button around a glyph.
    public func composerRoundButton(prominent: Bool = false) -> some View {
        modifier(ComposerRoundModifier(isProminent: prominent))
    }

    /// Draws a composer chip around a label.
    public func composerChip(isOn: Bool = false, isStacked: Bool = false) -> some View {
        modifier(ComposerChipModifier(isOn: isOn, isStacked: isStacked))
    }
}

/// The effort glyph: four bars filled by the value's place in the model's
/// list (SPEC 4).
public struct EffortBars: View {
    let fraction: Double

    public init(fraction: Double) {
        self.fraction = fraction
    }

    /// `(index + 1) / count` of the value's place, zero for `none` and for
    /// a value the list does not hold, so any list the server sends works.
    nonisolated public static func fraction(of value: String, in efforts: [String]) -> Double {
        guard value != "none", let index = efforts.firstIndex(of: value), !efforts.isEmpty else { return 0 }
        return Double(index + 1) / Double(efforts.count)
    }

    @ScaledMetric(relativeTo: .subheadline) private var size: CGFloat = 12

    public var body: some View {
        Image(systemName: "cellularbars", variableValue: fraction)
            .font(.system(size: min(size, 12 * ComposerMetrics.maxGlyphScale), weight: .semibold))
            .accessibilityHidden(true)
    }
}

/// The effort in effect, shown in the model chip (DECISIONS D91): present
/// only when the selected model lists efforts and the value is one of them.
public struct ModelChipEffort: Equatable, Sendable {
    public var label: String
    public var fraction: Double

    public init?(option: ModelSelectorOption?, reasoningEffort: String?) {
        guard let efforts = option?.reasoningEfforts, !efforts.isEmpty,
              let reasoningEffort, efforts.contains(reasoningEffort) else { return nil }
        label = formatReasoningEffort(reasoningEffort)
        fraction = EffortBars.fraction(of: reasoningEffort, in: efforts)
    }
}

/// The model chip: the display name as the web's trigger shows it
/// (`ModelSelector.tsx:127-128`), then bars for the effort in effect, which
/// VoiceOver names (DECISIONS P47). Only the name truncates.
public struct ModelChipLabel: View {
    let title: String
    let effort: ModelChipEffort?
    var showsChevron = true
    let accessibilityNameLines: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    /// - Parameter accessibilityNameLines: the most lines the name takes at
    ///   accessibility sizes; it takes one at the others.
    public init(title: String, effort: ModelChipEffort? = nil, showsChevron: Bool = true, accessibilityNameLines: Int = 2) {
        self.title = title
        self.effort = effort
        self.showsChevron = showsChevron
        self.accessibilityNameLines = accessibilityNameLines
    }

    /// VoiceOver reads the chip as one element: the name, then the effort.
    nonisolated public static func accessibilityValue(title: String, effort: ModelChipEffort?) -> String {
        guard let effort else { return title }
        return "\(title), \(effort.label)"
    }

    public var body: some View {
        let nameLines = typeSize.isAccessibilitySize ? accessibilityNameLines : 1
        HStack(spacing: 6) {
            Text(verbatim: title)
                .truncationMode(.tail)
                .lineLimit(nameLines)
            if let effort {
                EffortBars(fraction: effort.fraction)
                    .fixedSize()
            }
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
        }
        .composerChip(isStacked: nameLines > 1)
    }
}
