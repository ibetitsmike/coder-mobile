#if DEBUG
import CoderModels
import DesignKit
import SwiftUI

/// Every DesignKit token and glyph on one screen (`-CoderScreen DesignKit-Gallery`).
struct DesignKitGallery: View {
    var body: some View {
        List {
            Section {
                ForEach(CoderTextStyle.allCases, id: \.self) { style in
                    Text(verbatim: "\(style)").coderTextStyle(style)
                }
            } header: { SectionLabel("Type") }

            Section {
                ForEach(ChatStatus.knownCases, id: \.rawValue) { status in
                    Label { Text(ChatStatusAppearance(status).label) } icon: { ChatStatusGlyph(status) }
                }
                HStack {
                    PullRequestGlyph(.open)
                    PullRequestGlyph(.draft)
                    PullRequestGlyph(.merged)
                    PullRequestGlyph(.closed)
                    PullRequestGlyph(.count(3))
                    Spacer()
                    DiffStatText(additions: 42, deletions: 7)
                }
            } header: { SectionLabel("Chat status") }

            Section {
                WorkspaceStatusBadge(label: "Running", variant: .success, mark: .dot)
                WorkspaceStatusBadge(label: "Starting", variant: .pending, mark: .spinner)
                WorkspaceStatusBadge(label: "Stopped", variant: .inactive, mark: .none)
                WorkspaceStatusBadge(label: "Failed", variant: .failed, mark: .warning)
            } header: { SectionLabel("Workspace status") }

            Section {
                HStack(spacing: 12) {
                    LetterTile("Platform API")
                    LetterTile("Dashboard", size: 24)
                    AvatarView(name: "Jordan Lee")
                    CapsuleBadge("Outdated", color: CoderColor.contentLink)
                }
                CoderWordmark().frame(height: 22)
            } header: { SectionLabel("Tiles") }

            Section {
                ForEach(CoderColor.all, id: \.name) { name, color in
                    LabeledContent(name) {
                        RoundedRectangle(cornerRadius: 6).fill(color).frame(width: 60, height: 24)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(CoderColor.border))
                    }
                }
            } header: { SectionLabel("Color") }
        }
        .navigationTitle(Text(verbatim: "DesignKit"))
    }
}
#endif
