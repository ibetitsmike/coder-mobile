#if DEBUG
import DesignKit
import Foundation
import SwiftUI

struct BottomBarHarness: View {
    @State private var selection: BottomBarTab = .chats
    private let defaults = UserDefaults.standard

    var body: some View {
        let contrast = defaults.string(forKey: "CoderBarBackdrop") == "contrast"
        let barWidth = CGFloat(defaults.double(forKey: "CoderBarWidth"))
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(0..<40, id: \.self) { index in
                    row(index, contrast: contrast)
                }
            }
        }
        .background(CoderColor.surfacePrimary)
        .bottomBarRoom(.list(.chats))
        .harnessBottomBar(
            selection, create: "New chat",
            tabs: BottomBarTab.allCases.filter { !defaults.bool(forKey: "CoderBarThree") || $0 != .automations },
            width: barWidth > 0 ? barWidth : nil, onSelect: { selection = $0 }
        )
        .background(CoderColor.surfacePrimary)
    }

    private func row(_ index: Int, contrast: Bool) -> some View {
        let inverted = contrast && index % 2 == 1
        return HStack(spacing: 12) {
            if index % 3 == 0 {
                Image(systemName: "bubble.left.and.bubble.right")
                    .foregroundStyle(inverted ? CoderColor.contentInvert : CoderColor.contentLink)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "Chat \(index + 1)")
                    .font(.system(size: 15, weight: .semibold))
                Text(verbatim: "Caption \(index + 1)")
                    .font(.system(size: 13))
                    .foregroundStyle(inverted ? CoderColor.contentInvert : CoderColor.contentSecondary)
            }
            .foregroundStyle(inverted ? CoderColor.contentInvert : CoderColor.contentPrimary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(inverted ? CoderColor.contentPrimary : CoderColor.surfacePrimary)
    }
}

extension View {
    /// The shell's bar over a screen of the harness. `-CoderBarNeedsYou YES` lets the figure rise.
    func harnessBottomBar(
        _ selection: BottomBarTab, create: LocalizedStringKey, isShown: Bool = true,
        tabs: [BottomBarTab] = BottomBarTab.allCases, width: CGFloat? = nil, onSelect: @escaping (BottomBarTab) -> Void = { _ in }
    ) -> some View {
        modifier(HarnessBottomBar(
            selection: selection, create: create, isShown: isShown, tabs: tabs, width: width, onSelect: onSelect
        ))
    }
}

private struct HarnessBottomBar: ViewModifier {
    let selection: BottomBarTab
    let create: LocalizedStringKey
    let isShown: Bool
    let tabs: [BottomBarTab]
    let width: CGFloat?
    let onSelect: (BottomBarTab) -> Void
    @State private var tucking = BarTucking()

    func body(content: Content) -> some View {
        content
            .environment(\.barTucking, tucking)
            .onAppear { tucking.page = .list(selection) }
            .overlay(alignment: .bottom) {
                if isShown {
                    ShellBottomBar(
                        tabs: tabs, selection: selection,
                        needsYou: UserDefaults.standard.bool(forKey: "CoderBarNeedsYou") ? 1 : 0,
                        create: .init(title: create) {}, tucking: tucking, onSelect: onSelect
                    )
                    .frame(width: width)
                    .ignoresSafeArea(.keyboard)
                }
            }
    }
}
#endif
