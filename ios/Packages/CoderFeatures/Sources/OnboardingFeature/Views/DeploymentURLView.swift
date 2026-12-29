import DesignKit
import SwiftUI
import UIKit

/// Screens 02 Deployment URL and 04 Can't connect (docs/10). Screen 04 is
/// this screen in its failed state.
public struct DeploymentURLView: View {
    @Bindable var model: DeploymentURLModel
    /// Offered after a failed check of a deployment that takes a session
    /// token. Nil offers none.
    let onUseToken: (() -> Void)?
    @FocusState private var fieldFocused: Bool
    @State private var showsHelp = false
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(model: DeploymentURLModel, onUseToken: (() -> Void)? = nil) {
        self.model = model
        self.onUseToken = onUseToken
    }

    private var failure: ConnectFailureReport? {
        if case .failed(let report) = model.phase { return report }
        return nil
    }

    /// Changes whenever the footer under the field swaps its message.
    private var footerKey: Int {
        if failure != nil { return 1 }
        if model.showsInvalidInput { return 2 }
        if model.address?.isInsecure == true { return 3 }
        return 0
    }

    public var body: some View {
        ScrollViewReader { proxy in
            scaffold
                .onChange(of: fieldFocused) { revealField(proxy) }
                .onChange(of: footerKey) { revealField(proxy) }
        }
    }

    /// With the keyboard up the pinned actions cover the field's footer, so
    /// scroll the field to the top whenever the footer could be hidden.
    private func revealField(_ proxy: ScrollViewProxy) {
        guard fieldFocused else { return }
        withAnimation { proxy.scrollTo(Self.fieldRowID, anchor: .top) }
    }

    private static let fieldRowID = "url.field"

    private var scaffold: some View {
        OnboardingListScaffold(step: 1) {
            Section {
                Text(L10n.string("url.title"))
                    .coderTextStyle(.title)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .plainListRow(top: CoderMetrics.space16)
                if failure == nil {
                    Text(L10n.string("url.body"))
                        .coderTextStyle(.body)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .plainListRow(top: CoderMetrics.space12)
                }
                Text(L10n.string("url.field.label"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .plainListRow(top: CoderMetrics.space32, bottom: CoderMetrics.space12)
                    .id(Self.fieldRowID)
                field.plainListRow()
            } footer: {
                fieldFooter
                    .padding(.top, CoderMetrics.space4)
                    .onboardingSectionText()
            }

            if let failure {
                Section {
                    ForEach(failure.failure.advice, id: \.title) { advice in
                        AdviceRow(advice: advice).surfaceListRow()
                    }
                } header: {
                    SectionLabel(L10n.string("connect.what_to_check")).onboardingSectionText()
                }
                Section {
                    diagnosticsLine(failure).plainListRow()
                }
            } else if !model.recents.isEmpty {
                Section {
                    ForEach(model.recents) { recent in
                        Button {
                            Task { await model.choose(recent) }
                        } label: {
                            RecentRow(recent: recent)
                        }
                        .disabled(model.phase == .checking)
                        .surfaceListRow()
                        .swipeActions {
                            Button(L10n.string("url.recent.remove"), systemImage: "trash", role: .destructive) {
                                model.remove(recent)
                            }
                            // The app tint is white, which the role does not override.
                            .tint(CoderColor.destructive)
                        }
                    }
                } header: {
                    SectionLabel(L10n.string("url.recent")).onboardingSectionText()
                }
            }
        } actions: {
            if failure != nil {
                Button {
                    Task { await model.submit() }
                } label: {
                    ActionLabel(title: L10n.string("connect.try_again"), systemImage: "arrow.clockwise")
                }
                .primaryActionStyle()
                if let onUseToken { UseTokenButton(action: onUseToken) }
            } else {
                Button {
                    fieldFocused = false
                    Task { await model.submit() }
                } label: {
                    ActionLabel(title: L10n.string("url.continue"), isLoading: model.phase == .checking)
                }
                .primaryActionStyle()
                .disabled(!model.canContinue)

                Button(L10n.string("url.help")) { showsHelp = true }
                    .buttonStyle(.borderless)
                    .font(CoderTextStyle.rowTitle.font(size: 17))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(minHeight: CoderMetrics.touchTarget)
            }
        }
        .sheet(isPresented: $showsHelp) {
            WhereToFindSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    private var field: some View {
        HStack(spacing: CoderMetrics.space8) {
            Image(systemName: "globe")
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                // At accessibility sizes the scaled prefix would take most
                // of the field, so the host gets the width instead.
                if let prefix = model.schemePrefix, !dynamicTypeSize.isAccessibilitySize {
                    Text(verbatim: prefix)
                        .coderTextStyle(.code, size: 15)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                urlTextField
            }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .frame(minHeight: 56)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(fieldBorderColor, lineWidth: fieldFocused || failure != nil ? 1.5 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { fieldFocused = true }
        .padding(1)
    }

    /// At accessibility sizes the field wraps the address onto more lines
    /// (one line kept "coder.ex…"). A wrapping field types Return as a
    /// newline, which an address never has: it is dropped and submits.
    private var urlTextField: some View {
        TextField(
            L10n.string("url.field.placeholder"),
            text: $model.input,
            axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal
        )
            .lineLimit(1, atAccessibilitySizes: 4)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? CoderMetrics.space8 : 0)
            .font(CoderTextStyle.code.font(size: 15))
            .foregroundStyle(CoderColor.contentPrimary)
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .focused($fieldFocused)
            .disabled(model.phase == .checking)
            .onSubmit { submitOnce() }
            .onChange(of: model.input) { _, input in
                guard input.contains(where: \.isNewline) else { return }
                model.input = input.filter { !$0.isNewline }
                submitOnce()
            }
            .accessibilityLabel(L10n.string("url.field.label"))
    }

    /// A Return can reach both `onSubmit` and the newline filter; the second
    /// finds the check running.
    private func submitOnce() {
        Task {
            guard model.phase != .checking else { return }
            await model.submit()
        }
    }

    private var fieldBorderColor: Color {
        if failure != nil { return CoderColor.destructive }
        return fieldFocused ? CoderColor.contentLink : CoderColor.border
    }

    @ViewBuilder
    private var fieldFooter: some View {
        if let failure {
            fieldNotice(failure.failure.message, systemImage: "exclamationmark.triangle", color: CoderColor.destructive)
        } else if model.showsInvalidInput {
            fieldNotice(L10n.string("url.invalid"), systemImage: "exclamationmark.triangle", color: CoderColor.destructive)
        } else if model.address?.isInsecure == true {
            fieldNotice(L10n.string("url.insecure"), systemImage: "lock.open", color: CoderColor.warning)
        } else {
            Text(L10n.string("url.helper"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private func fieldNotice(_ message: String, systemImage: String, color: Color) -> some View {
        CardIconStack(alignment: .firstTextBaseline) {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
        } content: {
            // A host name is one long word: at accessibility sizes it is
            // wider than the line, so it may break after a dot rather than
            // mid label ("coder.example.co" / "m.").
            DotBreakingText(message, breaks: dynamicTypeSize.isAccessibilitySize)
                .fixedSize(horizontal: false, vertical: true)
        }
        .coderTextStyle(.callout)
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }

    private func diagnosticsLine(_ failure: ConnectFailureReport) -> some View {
        let request = BreakingText(failure.lastRequest, at: .url)
            .coderTextStyle(.meta)
            .foregroundStyle(CoderColor.contentSecondary)
            .fixedSize(horizontal: false, vertical: true)
        let copy = Button(copied ? L10n.string("connect.copied") : L10n.string("connect.copy")) {
            UIPasteboard.general.string = failure.diagnostics
            copied = true
        }
        .buttonStyle(.borderless)
        .coderTextStyle(.callout)
        .foregroundStyle(CoderColor.contentLink)
        return ViewThatFits(in: .horizontal) {
            if !dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: CoderMetrics.space12) {
                    request
                    Spacer(minLength: 0)
                    copy
                }
            }
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                request
                copy
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct RecentRow: View {
    let recent: RecentDeployment

    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            IconTile(systemImage: "clock")
            VStack(alignment: .leading, spacing: 2) {
                DotBreakingText(recent.address.displayHost)
                    .coderTextStyle(.codeTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
                Text(subtitle)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        let relative = recent.lastUsedAt.formatted(.relative(presentation: .named))
        return L10n.format(recent.signedOut ? "url.recent.signed_out" : "url.recent.last_used", relative)
    }
}

/// At accessibility sizes the tile goes above the text: beside it, a title
/// word such as "administrator" is wider than the line and breaks inside.
private struct AdviceRow: View {
    let advice: ConnectFailure.Advice
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: CoderMetrics.space12))
        layout {
            IconTile(systemImage: advice.systemImage)
            VStack(alignment: .leading, spacing: 2) {
                Text(advice.title)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Text(advice.detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A 36 pt rounded tile holding an SF Symbol (`k-tile`).
struct IconTile: View {
    let systemImage: String
    var tint: Color = CoderColor.contentSecondary
    var fill: Color = CoderColor.surfaceTertiary
    var size: CGFloat = CoderMetrics.tileSize

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size > CoderMetrics.tileSize ? 20 : 17))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).fill(fill))
            .accessibilityHidden(true)
    }
}

/// The "Where do I find this?" help sheet.
private struct WhereToFindSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: CoderMetrics.space16) {
                Text(L10n.string("url.help.browser"))
                Text(L10n.string("url.help.admin"))
                Spacer()
            }
            .coderTextStyle(.body)
            .foregroundStyle(CoderColor.contentSecondary)
            .padding(CoderMetrics.onboardingMargin)
            .frame(maxWidth: .infinity, alignment: .leading)
            .navigationTitle(L10n.string("url.help.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.string("url.help.done")) { dismiss() }
                }
            }
        }
    }
}
