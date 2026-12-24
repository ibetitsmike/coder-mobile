#if DEBUG
import CoderAPI
import CoderDemo
import DesignKit
import Foundation
import ProjectsFeature
import QueryCache
import SwiftUI

/// The project icon picker (`IconField/EmojiPicker.tsx`) and the icon
/// field, with icons served by the demo deployment.
@MainActor
enum IconPickerHarness {
    nonisolated static let screenIDs = [
        "Debug-IconPicker", "Debug-IconPicker-Icons", "Debug-IconPicker-Search", "Debug-IconPicker-Empty",
        "Debug-IconPicker-SkinTone",
        "Debug-ProjectForm-IconEmoji", "Debug-ProjectForm-IconSVG", "Debug-ProjectForm-IconBroken",
        "Debug-SVGTiles", "Debug-SVGTiles-Page", "DuoOpen-IconPicker",
    ]

    /// The demo's built-in icons; `/icon/broken.svg` is an SVG that does
    /// not parse.
    static let store: RemoteIconStore = {
        let fetcher = try? ImageFetcher.live(client: DemoServer().makeClient())
        return RemoteIconStore(deployment: DemoServer.baseURL) { url in
            if url.lastPathComponent == "broken.svg" { return Data("<svg><rect".utf8) }
            if url.lastPathComponent == "portrait.png" { return portrait() }
            guard let fetcher else { throw URLError(.fileDoesNotExist) }
            return try await fetcher.fetchSameOrigin(url)
        }
    }()

    /// A stand-in photo, wider than it is tall.
    nonisolated private static func portrait() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 240, height: 160)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 240, height: 160))
            UIColor.systemOrange.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 90, y: 30, width: 60, height: 60))
            context.cgContext.fillEllipse(in: CGRect(x: 60, y: 100, width: 120, height: 120))
        }
    }

    static let tileIcons = [
        "Platform API": "/icon/go.svg", "Dashboard": "/icon/github.svg", "Reliability": "/emojis/1f9ea.png",
        "Billing": "/icon/docker.svg", "Docs": "/icon/broken.svg", "Design system": "/icon/postgres.svg",
    ]

    static func screen(_ id: String) -> AnyView? {
        let view: AnyView
        switch id {
        case "Debug-IconPicker", "Debug-IconPicker-Icons", "Debug-IconPicker-Search", "Debug-IconPicker-Empty",
             "Debug-IconPicker-SkinTone":
            view = AnyView(HarnessIconPicker(model: picker(id)))
        case "Debug-ProjectForm-IconEmoji":
            view = AnyView(HarnessIconForm(icon: "/emojis/1f44b-1f3fd.png"))
        case "Debug-ProjectForm-IconSVG":
            view = AnyView(HarnessIconForm(icon: "/icon/docker.svg"))
        case "Debug-ProjectForm-IconBroken":
            view = AnyView(HarnessIconForm(icon: "/icon/broken.svg"))
        case "Debug-SVGTiles":
            view = AnyView(HarnessProjects(variant: .list, icons: tileIcons))
        case "Debug-SVGTiles-Page":
            view = AnyView(HarnessProjects(variant: .page, icons: tileIcons))
        case "DuoOpen-IconPicker":
            // The picker's popover from an Emoji button, as the icon field
            // opens it on a wide screen; the form's own field would raise
            // the software keyboard over it.
            view = AnyView(HarnessProjects(variant: .list, icons: tileIcons).overlay {
                HarnessIconPicker(model: picker(id), showsButton: true)
            })
        default:
            return nil
        }
        return AnyView(view.environment(\.remoteIcons, store))
    }

    /// A picker with its own skin-tone store, so screens do not leak a
    /// tone into each other or into the app.
    static func picker(_ id: String) -> EmojiPickerModel {
        let defaults = UserDefaults(suiteName: "IconPickerHarness")!
        defaults.removePersistentDomain(forName: "IconPickerHarness")
        let model = EmojiPickerModel(defaults: defaults)
        switch id {
        case "Debug-IconPicker-Icons":
            if let icons = model.data.categories.last { model.showCategory(icons.index) }
        case "Debug-IconPicker-Search":
            model.query = "cat"
        case "Debug-IconPicker-Empty":
            model.query = "zzzz"
        case "Debug-IconPicker-SkinTone":
            for _ in 0..<3 { model.cycleSkinTone() }
        default:
            break
        }
        return model
    }
}

/// The picker as the icon field opens it on a phone.
private struct HarnessIconPicker: View {
    let model: EmojiPickerModel
    var showsButton = false
    @State private var isPresented = false

    var body: some View {
        Group {
            if showsButton {
                Button("Emoji") { isPresented = true }
                    .buttonStyle(.bordered)
                    .iconPicker(isPresented: $isPresented, model: model) { _ in }
            } else {
                Color.clear
                    .iconPicker(isPresented: $isPresented, model: model) { _ in }
            }
        }
        .onAppear { isPresented = true }
    }
}

/// The create form with `icon` typed in the icon field.
private struct HarnessIconForm: View {
    let icon: String
    @State private var form: ProjectFormModel?

    var body: some View {
        ZStack {
            // Something to hang the task on before the form exists.
            Color.clear
            if let form { ProjectFormSheet(model: form) { _ in } }
        }
        .task {
            let list = ProjectsListModel(
                cache: QueryCache(), service: ProjectsHarness.service(), currentUserID: ProjectsHarness.userID,
                knownChats: { [] }, pins: ProjectsHarness.pins(cache: QueryCache())
            )
            // The form offers the organizations the list has loaded.
            list.start()
            for _ in 0..<50 where list.organizations == nil {
                try? await Task.sleep(for: .milliseconds(20))
            }
            let form = list.makeCreateForm()
            form.name = "Design system"
            form.icon = icon
            self.form = form
        }
    }
}
#endif
