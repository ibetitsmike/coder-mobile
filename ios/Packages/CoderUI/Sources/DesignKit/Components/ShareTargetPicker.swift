import CoderModels
import SwiftUI

/// The avatar, name and second line of a user or group.
public struct PrincipalLabel: View {
    let title: String
    let subtitle: String?
    let isGroup: Bool
    let picture: String?

    public init(title: String, subtitle: String?, isGroup: Bool, picture: String?) {
        self.title = title
        self.subtitle = subtitle
        self.isGroup = isGroup
        self.picture = picture
    }

    public init(group: some SharedGroup) {
        self.init(title: group.title, subtitle: group.subtitle, isGroup: true, picture: group.avatarURL)
    }

    public init(target: ShareTarget) {
        switch target {
        case .group(let group): self.init(group: group)
        case .user(let member): self.init(title: member.username, subtitle: member.email, isGroup: false, picture: member.avatarURL)
        }
    }

    public var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).lineLimit(1, atAccessibilitySizes: nil).foregroundStyle(CoderColor.contentPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(1, atAccessibilitySizes: nil)
                }
            }
        } icon: {
            AvatarView(name: title, picture: picture, isGroup: isGroup, size: 32)
        }
    }
}

/// The row that opens the picker: the chosen user or group, or a prompt.
public struct ShareTargetLink: View {
    let options: ShareTargetOptions
    let excluded: Set<String>
    @Binding var selection: ShareTarget?
    let title: String

    public init(options: ShareTargetOptions, excluding excluded: Set<String>, selection: Binding<ShareTarget?>, title: String) {
        self.options = options
        self.excluded = excluded
        _selection = selection
        self.title = title
    }

    public var body: some View {
        NavigationLink {
            ShareTargetPicker(options: options, excluded: excluded, selection: $selection, title: title)
        } label: {
            if let selection {
                PrincipalLabel(target: selection)
            } else {
                Text(DK.string("share.placeholder")).foregroundStyle(CoderColor.contentSecondary)
            }
        }
    }
}

/// `UserOrGroupAutocomplete.tsx` (docs/06 section 6.3) as a pushed
/// searchable list.
private struct ShareTargetPicker: View {
    let options: ShareTargetOptions
    let excluded: Set<String>
    @Binding var selection: ShareTarget?
    let title: String
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let matches = options.matching(query, excluding: excluded)
        List {
            if let error = options.error {
                Text(verbatim: error).foregroundStyle(CoderColor.destructive)
            } else if !options.isLoaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if matches.isEmpty {
                Text(DK.string("share.noResults")).foregroundStyle(CoderColor.contentSecondary)
            }
            ForEach(matches) { target in
                Button {
                    selection = target
                    dismiss()
                } label: {
                    HStack {
                        PrincipalLabel(target: target)
                        Spacer()
                        if target == selection {
                            Image(systemName: "checkmark").foregroundStyle(CoderColor.contentLink)
                        }
                    }
                }
                .accessibilityAddTraits(target == selection ? .isSelected : [])
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: DK.string("share.placeholder"))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await options.load() }
    }
}
