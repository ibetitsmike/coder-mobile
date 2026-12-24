import CoderAuth
import DesignKit
import SwiftUI

/// The saved deployments behind "Switch deployment" (docs/10 screen 17).
/// Choosing a signed-out one signs in again; "Add Deployment" returns to
/// screen 02. Edit, the context menu and a swipe remove the others after a
/// confirmation (device-only).
public struct AccountSwitcherView: View {
    let current: DeploymentID?
    let accounts: [SavedAccount]
    let onSelect: (SavedAccount) -> Void
    let onAdd: () -> Void
    let onRemove: (SavedAccount) -> Void
    let onClose: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editMode = EditMode.inactive
    @State private var removeTarget: SavedAccount?

    /// `onClose` adds a close button, for the sheet.
    public init(
        current: DeploymentID?,
        accounts: [SavedAccount],
        onSelect: @escaping (SavedAccount) -> Void,
        onAdd: @escaping () -> Void,
        onRemove: @escaping (SavedAccount) -> Void,
        onClose: (() -> Void)? = nil
    ) {
        self.current = current
        self.accounts = accounts
        self.onSelect = onSelect
        self.onAdd = onAdd
        self.onRemove = onRemove
        self.onClose = onClose
    }

    public var body: some View {
        let removable = DeploymentRemoval.removable(accounts, current: current)
        List {
            Section {
                ForEach(accounts) { account in
                    accountRow(account)
                }
                .onDelete { offsets in
                    removeTarget = DeploymentRemoval.removable(accounts, at: offsets, current: current).first
                }
            } footer: {
                if editMode.isEditing, current != nil {
                    Text(L10n.string("switcher.current.footer"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            Section {
                Button(action: onAdd) {
                    Label(L10n.string("switcher.add"), systemImage: "plus")
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentLink)
                }
                .disabled(editMode.isEditing)
                .surfaceListRow(minHeight: 48)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("switcher.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close, action: onClose)
                }
            }
            if !removable.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
        }
        .onChange(of: removable.isEmpty) { _, isEmpty in
            if isEmpty { editMode = .inactive }
        }
        .confirmationDialog(
            L10n.string("switcher.remove.confirm.title"),
            isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
            titleVisibility: .visible,
            presenting: removeTarget
        ) { account in
            Button(L10n.string("switcher.remove"), role: .destructive) {
                removeTarget = nil
                onRemove(account)
            }
        } message: { account in
            // The host goes in the message, which wraps; the title truncates.
            Text(verbatim: String(
                format: L10n.device(DeploymentRemoval.messageKey(account)), locale: .current, account.deployment.displayHost
            ))
        }
        .environment(\.editMode, $editMode)
    }

    private func accountRow(_ account: SavedAccount) -> some View {
        let isRemovable = DeploymentRemoval.isRemovable(account, current: current)
        return Button {
            // Not `.disabled`: that also greys out the row's Remove action.
            if !editMode.isEditing { onSelect(account) }
        } label: {
            row(account)
        }
        .disabled(account.deployment == current)
        .surfaceListRow(minHeight: 60)
        .deleteDisabled(!isRemovable)
        .swipeActions {
            if isRemovable {
                Button(L10n.string("switcher.remove"), role: .destructive) { removeTarget = account }
                    // The app tint is white, which the role does not override.
                    .tint(CoderColor.destructive)
            }
        }
        .contextMenu {
            if isRemovable {
                Button(L10n.string("switcher.remove"), systemImage: "trash", role: .destructive) { removeTarget = account }
            }
        }
    }

    /// The host tells deployments apart, so at accessibility sizes it wraps
    /// after its dots, under the avatar and the checkmark for the width: beside
    /// them a line held seven characters and broke "coder.e" over "xample.".
    private func row(_ account: SavedAccount) -> some View {
        let stacks = dynamicTypeSize.isAccessibilitySize
        let lineLimit: Int? = stacks ? nil : 1
        let details = VStack(alignment: .leading, spacing: 2) {
            DotBreakingText(account.deployment.displayHost, breaks: stacks)
                .coderTextStyle(.codeTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(lineLimit)
            meta(account, stacks: stacks)
                .coderTextStyle(.meta)
                .foregroundStyle(CoderColor.contentSecondary)
                .lineLimit(lineLimit)
        }
        return Group {
            if stacks {
                VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                    HStack {
                        AvatarView(name: account.displayName, picture: account.picture, size: 36)
                        Spacer(minLength: 0)
                        checkmark(account)
                    }
                    details
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: CoderMetrics.space12) {
                    AvatarView(name: account.displayName, picture: account.picture, size: 36)
                    details
                    Spacer(minLength: 0)
                    checkmark(account)
                }
            }
        }
        .contentShape(Rectangle())
    }

    /// "jordan · Signed out" on one line; at accessibility sizes, when that
    /// does not fit, two lines without the dot, so no line ends with it.
    @ViewBuilder
    private func meta(_ account: SavedAccount, stacks: Bool) -> some View {
        let signedOut = L10n.string("switcher.signed_out")
        if !account.signedOut {
            Text(verbatim: account.username)
        } else if stacks {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: "\(account.username) · \(signedOut)")
                    .lineLimit(1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: account.username)
                    Text(verbatim: signedOut)
                }
            }
        } else {
            Text(verbatim: "\(account.username) · \(signedOut)")
        }
    }

    @ViewBuilder
    private func checkmark(_ account: SavedAccount) -> some View {
        if account.deployment == current {
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityLabel(L10n.string("switcher.current"))
        }
    }
}

/// Which saved deployments the switcher removes, and what it says first.
enum DeploymentRemoval {
    /// The current deployment is the session in use: it leaves by signing
    /// out in Settings, not from this list.
    static func isRemovable(_ account: SavedAccount, current: DeploymentID?) -> Bool {
        account.deployment != current
    }

    static func removable(_ accounts: [SavedAccount], current: DeploymentID?) -> [SavedAccount] {
        accounts.filter { isRemovable($0, current: current) }
    }

    static func removable(_ accounts: [SavedAccount], at offsets: IndexSet, current: DeploymentID?) -> [SavedAccount] {
        offsets.map { accounts[$0] }.filter { isRemovable($0, current: current) }
    }

    /// Removing a deployment that is still signed in signs it out first.
    static func messageKey(_ account: SavedAccount) -> String {
        account.signedOut ? "switcher.remove.confirm.message.signed_out" : "switcher.remove.confirm.message"
    }
}
