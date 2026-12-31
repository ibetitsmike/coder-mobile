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
        .safeAreaInset(edge: .bottom) {
            ShellBottomBar(
                tabs: BottomBarTab.allCases.filter { !defaults.bool(forKey: "CoderBarThree") || $0 != .automations },
                selection: selection,
                needsYou: defaults.bool(forKey: "CoderBarNeedsYou") ? 1 : 0,
                create: .init(title: "New chat") {},
                onSelect: { selection = $0 }
            )
            .frame(width: barWidth > 0 ? barWidth : nil)
        }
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
    /// The shell's bar over a screen of the harness.
    func harnessBottomBar(_ selection: BottomBarTab, create: LocalizedStringKey, isShown: Bool = true) -> some View {
        overlay(alignment: .bottom) {
            if isShown {
                ShellBottomBar(
                    tabs: BottomBarTab.allCases, selection: selection, needsYou: 0, create: .init(title: create) {}, onSelect: { _ in }
                )
                .ignoresSafeArea(.keyboard)
            }
        }
    }
}
#endif
