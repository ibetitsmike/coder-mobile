import SwiftUI

/// The web's switch (`components/Switch/Switch.tsx`, `.dark` tokens). On:
/// a filled track with the thumb cut out of it, so the row shows through.
/// Off: an outlined track with a filled thumb. The system switch draws its
/// white thumb on the white track that the app's tint gives it.
public struct CoderSwitchToggleStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        CoderSwitch(configuration: configuration)
    }
}

extension ToggleStyle where Self == CoderSwitchToggleStyle {
    public static var coderSwitch: CoderSwitchToggleStyle { CoderSwitchToggleStyle() }
}

private struct CoderSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.labelsVisibility) private var labelsVisibility
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // `h-5 w-9` with a `size-4` thumb, at the body size.
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 36

    var body: some View {
        if labelsVisibility == .hidden {
            button
        } else if dynamicTypeSize.isAccessibilitySize {
            // The system switch's layout at these sizes: beside the scaled
            // track the label would wrap a word or two per line.
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                configuration.label
                button
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 0)
                button
            }
        }
    }

    private var button: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { configuration.isOn.toggle() }
        } label: {
            track
                .frame(minWidth: CoderMetrics.touchTarget, minHeight: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var track: some View {
        let thumb = height - 4
        let isOn = configuration.isOn
        return ZStack(alignment: isOn ? .trailing : .leading) {
            if isOn {
                Capsule()
                    .fill(isEnabled ? CoderColor.surfaceInvertPrimary : CoderColor.surfaceTertiary)
                    .mask {
                        ZStack(alignment: .trailing) {
                            Rectangle()
                            Circle()
                                .frame(width: thumb, height: thumb)
                                .padding(.trailing, 2)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                    }
            } else {
                let color = isEnabled ? CoderColor.borderControl : CoderColor.border
                Capsule().strokeBorder(color, lineWidth: 1)
                Circle()
                    .fill(color)
                    .frame(width: thumb, height: thumb)
                    .padding(.leading, 2)
            }
        }
        .frame(width: width, height: height)
    }
}
