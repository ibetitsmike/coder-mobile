import SwiftUI

/// The title over a list of the regular layout, with the button that creates one of its items.
public struct SidebarTitleRow: View {
    let title: String
    let createLabel: String
    let systemImage: String
    let onCreate: (() -> Void)?

    public init(_ title: String, createLabel: String, systemImage: String, onCreate: (() -> Void)?) {
        self.title = title
        self.createLabel = createLabel
        self.systemImage = systemImage
        self.onCreate = onCreate
    }

    public var body: some View {
        HStack {
            ExitDemoBadge()
            Text(verbatim: title)
                .coderTextStyle(.title, size: 20)
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let onCreate {
                Button(action: onCreate) {
                    Label(createLabel, systemImage: systemImage)
                        .labelStyle(.iconOnly)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(CoderColor.contentPrimary)
                        .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .help(createLabel)
                .accessibilityShowsLargeContentViewer()
            }
        }
        .frame(minHeight: CoderMetrics.touchTarget)
    }
}
