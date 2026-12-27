import DesignKit
import DiffKit
import Foundation
import SwiftUI

struct HiddenLinesRow: View {
    let lines: HiddenLines
    let isLoading: Bool
    let failure: HiddenLinesModel.Failure?
    let onOpen: (HiddenLinesModel.End) -> Void

    nonisolated static func label(_ lines: HiddenLines) -> String {
        guard let count = lines.count else { return L10n.string("diff.hidden.unknown") }
        if count == 1 { return L10n.string("diff.hidden.one") }
        return L10n.format("diff.hidden.other", count.formatted())
    }

    nonisolated static func singleTap(_ lines: HiddenLines) -> HiddenLinesModel.End {
        if lines.isFirst { return .end }
        if lines.isLast { return .start }
        return .all
    }

    private static func failureText(_ failure: HiddenLinesModel.Failure) -> String {
        [failure.message, failure.detail].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        row {
            if lines.opensInSteps {
                steppedRow
            } else {
                Button {
                    onOpen(Self.singleTap(lines))
                } label: {
                    HStack(spacing: 8) {
                        if isLoading { ProgressView().controlSize(.small) }
                        else {
                            Image(systemName: lines.isFirst ? "chevron.up" : lines.isLast ? "chevron.down" : "chevron.up.chevron.down")
                                .foregroundStyle(CoderColor.contentSecondary).accessibilityHidden(true)
                        }
                        text
                    }
                    .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .disabled(isLoading)
                .accessibilityHint(L10n.string("diff.hidden.expand"))
            }
        }
        .onChange(of: failure) { _, newValue in
            guard let newValue else { return }
            AccessibilityNotification.Announcement(Self.failureText(newValue)).post()
        }
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, lines.opensInSteps ? 4 : 0)
            .background(CoderColor.surfaceSecondary).buttonStyle(.plain)
    }

    @ViewBuilder
    private var steppedRow: some View {
        HStack(spacing: 8) {
            if isLoading { ProgressView() } else {
                if !lines.isFirst { stepButton("chevron.down", end: .start, key: "diff.hidden.after") }
                if !lines.isLast { stepButton("chevron.up", end: .end, key: "diff.hidden.before") }
            }
            text
            if !isLoading { Button { onOpen(.all) } label: {
                Text(L10n.string("diff.hidden.expandAll")).coderTextStyle(.meta).foregroundStyle(CoderColor.contentLink).fixedSize()
                    .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
            } }
        }
    }

    private func stepButton(_ image: String, end: HiddenLinesModel.End, key: String) -> some View {
        Button { onOpen(end) } label: { Image(systemName: image).frame(width: 44, height: 44).contentShape(Rectangle()).foregroundStyle(CoderColor.contentSecondary) }
            .accessibilityLabel(L10n.format(key, HiddenLines.linesPerStep.formatted()))
    }

    @ViewBuilder
    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Self.label(lines)).coderTextStyle(.meta).foregroundStyle(CoderColor.contentSecondary)
            if let failure {
                Text(Self.failureText(failure)).coderTextStyle(.meta).foregroundStyle(CoderColor.destructive)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
