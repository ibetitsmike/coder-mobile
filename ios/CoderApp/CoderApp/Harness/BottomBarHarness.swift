#if DEBUG
import DesignKit
import SwiftUI

extension View {
    /// The shell's bar with this screen in its place. `-CoderBarNeedsYou YES` puts a number on
    /// Agents, `-CoderBarThree YES` leaves Automations out.
    func harnessBottomBar(_ selection: BottomBarTab, create: LocalizedStringKey, icon: ImageResource) -> some View {
        modifier(HarnessBottomBar(selection: selection, create: .init(title: create, icon: icon) {}))
    }
}

private struct HarnessBottomBar: ViewModifier {
    let selection: BottomBarTab
    let create: ShellCreate
    private let defaults = UserDefaults.standard
    @Environment(\.usesTightShell) private var isTight
    @Environment(\.shellLayout) private var layout

    @ViewBuilder func body(content: Content) -> some View {
        // The shell has its rail there.
        if layout == .regular { content } else { tabs(content) }
    }

    private func tabs(_ content: Content) -> some View {
        TabView(selection: Binding { BarItem.place(selection.id) } set: { _ in }) {
            ForEach(BottomBarTab.allCases.filter { !defaults.bool(forKey: "CoderBarThree") || $0 != .automations }, id: \.self) { tab in
                PlaceTab(tab: tab, needsYou: HarnessWideList.needsYou) {
                    if tab == selection { content }
                }
            }
            CreateTab(create: create)
        }
        .bottomTabBar(isTight: isTight)
        .environment(\.placeTitles, BottomBarTab.allCases.map(\.title))
    }
}
#endif
