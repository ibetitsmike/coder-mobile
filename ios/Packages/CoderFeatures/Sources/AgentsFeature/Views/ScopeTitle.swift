import CoderModels
import DesignKit
import SwiftUI

/// What the title menu's rows do.
struct ScopeMenuActions {
    var select: (String?) -> Void
    var showAllProjects: () -> Void
    var newProject: () -> Void
    var manageProjects: () -> Void
    var projectSettings: () -> Void
    var retry: () -> Void
    var opened: () -> Void
}

/// The Agents list's title: the scope's name and a chevron that open the
/// project menu (DECISIONS.md O8, SPEC section 3).
struct ScopeTitleButton: View {
    enum Style { case large, inline, sidebar }

    let menu: ScopeMenu
    let style: Style
    /// Where the title has no gear, "Project settings" is a row.
    let showsProjectSettingsInMenu: Bool
    let actions: ScopeMenuActions

    var body: some View {
        if menu.availability == .unavailable {
            titleText
                .accessibilityAddTraits(.isHeader)
        } else {
            Menu {
                ScopeMenuContent(menu: menu, showsProjectSettings: showsProjectSettingsInMenu, actions: actions)
                    .onAppear(perform: actions.opened)
            } label: {
                HStack(alignment: .center, spacing: style == .large ? 10 : 6) {
                    titleText
                    chevron
                        .layoutPriority(1)
                }
                .frame(minHeight: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel(menu.hasUnreadElsewhere
                ? L10n.format("scope.title.unread_elsewhere", menu.title)
                : menu.title)
            .accessibilityHint(L10n.string("scope.title.hint"))
            // The list's section header adds the heading trait; SPEC 13
            // makes the title a button only.
            .accessibilityRemoveTraits(.isHeader)
        }
    }

    private var titleText: some View {
        Text(verbatim: menu.title)
            .coderTextStyle(style == .large ? .title : .rowTitle, size: style == .large ? nil : style == .sidebar ? 20 : 17)
            .foregroundStyle(CoderColor.contentPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .truncationMode(.tail)
    }

    private var chevron: some View {
        let size: CGFloat = style == .large ? 26 : 20
        return Image(systemName: "chevron.down")
            .font(.system(size: style == .large ? 12 : 10, weight: .bold))
            .foregroundStyle(CoderColor.contentPrimary)
            .frame(width: size, height: size)
            .background(Circle().fill(CoderColor.surfaceTertiary))
            .overlay(alignment: .topTrailing) {
                if menu.hasUnreadElsewhere {
                    Circle()
                        .fill(CoderColor.contentLink)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(CoderColor.surfacePrimary, lineWidth: 1.5))
                        .offset(x: 2, y: -2)
                }
            }
            .accessibilityHidden(true)
    }
}

/// The menu's rows (SPEC section 4), shared by the large and inline title.
struct ScopeMenuContent: View {
    let menu: ScopeMenu
    let showsProjectSettings: Bool
    let actions: ScopeMenuActions
    @Environment(\.remoteIcons) private var icons
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Section {
            scopeToggle(projectID: nil) {
                Label {
                    Text(L10n.string("scope.all_chats"))
                } icon: {
                    if menu.allChatsHasUnread { MenuGlyph.unreadDot(scheme) }
                }
            }
            .accessibilityValue(menu.allChatsHasUnread ? L10n.string("scope.mark.unread") : "")
        }
        switch menu.availability {
        case .failed:
            Section {
                Text(L10n.string("scope.load_failed"))
                Button(L10n.string("scope.retry"), action: actions.retry)
            }
        case .loaded where !menu.rows.isEmpty:
            Section {
                ForEach(menu.rows) { row in
                    scopeToggle(projectID: row.id) {
                        Label {
                            Text(verbatim: row.label)
                        } icon: {
                            MenuGlyph.project(row.project.name, image: icons?.image(for: row.project.icon), activity: row.activity, scheme)
                        }
                    }
                    .accessibilityValue(Self.value(row.activity))
                }
                if menu.showsAllProjects {
                    Button(action: actions.showAllProjects) {
                        Label {
                            Text(L10n.format("scope.all_projects_count", menu.projectCount))
                        } icon: {
                            MenuGlyph.allProjects(hasUnread: menu.hiddenHaveUnread, scheme)
                        }
                    }
                    .accessibilityLabel(L10n.string("scope.all_projects"))
                    .accessibilityValue(L10n.format("scope.project_count", menu.projectCount))
                }
            }
        default:
            EmptyView()
        }
        Section {
            if showsProjectSettings, menu.scopedProjectID != nil {
                Button(L10n.string("scope.project_settings"), systemImage: "slider.horizontal.3", action: actions.projectSettings)
            }
            if menu.canCreateProject {
                Button(L10n.string("scope.new_project"), systemImage: "plus", action: actions.newProject)
            }
            if menu.projectCount > 0 {
                Button(L10n.string("scope.manage_projects"), systemImage: "folder", action: actions.manageProjects)
            }
        }
    }

    /// A row with the system checkmark on the current scope. Choosing the
    /// checked row again keeps it.
    private func scopeToggle(projectID: String?, @ViewBuilder label: () -> some View) -> some View {
        Toggle(isOn: Binding(get: { menu.scopedProjectID == projectID }, set: { _ in actions.select(projectID) }), label: label)
    }

    static func value(_ activity: ProjectActivity?) -> String {
        switch activity {
        case .needsAttention: L10n.string("scope.mark.needs_attention")
        case .working: L10n.string("scope.mark.working")
        case .unread: L10n.string("scope.mark.unread")
        case nil: ""
        }
    }
}

/// Images for system menu rows, which take one image each and draw no
/// custom views: the project tile with its mark as a badge (a filled dot
/// for unread, a dotted ring for working, an amber "!" for needs
/// attention, so they differ in shape).
@MainActor
enum MenuGlyph {
    private struct Key: Hashable {
        var letter: String
        var image: ObjectIdentifier?
        var activity: ProjectActivity?
        var scheme: ColorScheme
    }

    private struct MagnifierKey: Hashable {
        var hasUnread: Bool
        var scheme: ColorScheme
    }

    private static var cache: [Key: UIImage] = [:]
    private static var dots: [ColorScheme: UIImage] = [:]
    private static var magnifiers: [MagnifierKey: UIImage] = [:]

    static func project(_ name: String, image icon: UIImage?, activity: ProjectActivity?, _ scheme: ColorScheme) -> Image {
        let key = Key(letter: name.first.map { String($0).uppercased() } ?? "?", image: icon.map(ObjectIdentifier.init), activity: activity, scheme: scheme)
        if let image = cache[key] { return Image(uiImage: image) }
        let image = render(TileWithMark(name: name, icon: icon, activity: activity), scheme)
        cache[key] = image
        return Image(uiImage: image)
    }

    static func unreadDot(_ scheme: ColorScheme) -> Image {
        if let dot = dots[scheme] { return Image(uiImage: dot) }
        let image = render(Circle().fill(CoderColor.contentLink).frame(width: 9, height: 9).frame(width: 24, height: 24), scheme)
        dots[scheme] = image
        return Image(uiImage: image)
    }

    /// The "All projects" magnifier, with the unread dot as a badge when a
    /// project outside the menu has an unread chat.
    static func allProjects(hasUnread: Bool, _ scheme: ColorScheme) -> Image {
        let key = MagnifierKey(hasUnread: hasUnread, scheme: scheme)
        if let image = magnifiers[key] { return Image(uiImage: image) }
        let image = render(
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
                .frame(width: 22, height: 22)
                .frame(width: 26, height: 26, alignment: .bottomLeading)
                .overlay(alignment: .topTrailing) {
                    if hasUnread { Badge.unread }
                },
            scheme
        )
        magnifiers[key] = image
        return Image(uiImage: image)
    }

    private static func render(_ view: some View, _ scheme: ColorScheme) -> UIImage {
        MenuImage.render(view, colorScheme: scheme, scale: 3)
    }

    private enum Badge {
        static var unread: some View {
            Circle()
                .fill(CoderColor.contentLink)
                .frame(width: 10, height: 10)
                .overlay(Circle().strokeBorder(CoderColor.surfaceSecondary, lineWidth: 1.5))
        }

        static var needsAttention: some View {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(CoderColor.warning)
                .background(Circle().fill(CoderColor.surfaceSecondary).padding(-1))
        }
    }

    private struct TileWithMark: View {
        let name: String
        let icon: UIImage?
        let activity: ProjectActivity?

        var body: some View {
            ProjectTile(name: name, image: icon, size: 22)
                .frame(width: 26, height: 26, alignment: .bottomLeading)
                .overlay(alignment: .topTrailing) {
                    switch activity {
                    case .needsAttention:
                        Badge.needsAttention
                    case .unread:
                        Badge.unread
                    case .working:
                        Image(systemName: "circle.dotted")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(CoderColor.contentPrimary)
                            .background(Circle().fill(CoderColor.surfaceSecondary).padding(-1))
                    case nil:
                        EmptyView()
                    }
                }
        }
    }
}

/// The gear at the end of the scoped large title, which opens the project's
/// settings. It scales with the title and never gives up width to it.
struct ProjectSettingsButton: View {
    let action: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var glyph: CGFloat = 20

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .font(.system(size: glyph, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
                .frame(width: max(CoderMetrics.touchTarget, glyph + 24), height: max(CoderMetrics.touchTarget, glyph + 24))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.string("scope.project_settings"))
        .fixedSize()
        .layoutPriority(2)
    }
}
