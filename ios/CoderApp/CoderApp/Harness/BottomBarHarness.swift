#if DEBUG
import DesignKit
import Foundation
import SwiftUI

struct BottomBarHarness: View {
    @State private var selection: BottomBarTab = .chats
    @State private var motion = CoderFigureMotion()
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
            VStack(alignment: .trailing, spacing: 24) {
                Button(action: {}) {
                    Label("New chat", systemImage: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(CoderColor.contentInvert)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 56)
                        .background(CoderColor.surfaceInvertPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 16)
                BottomBar(
                    tabs: BottomBarTab.allCases.filter { !defaults.bool(forKey: "CoderBarThree") || $0 != .automations },
                    selection: selection,
                    needsYou: defaults.bool(forKey: "CoderBarNeedsYou") ? 1 : 0,
                    motion: motion,
                    onSelect: { selection = $0 }
                )
                .frame(width: barWidth > 0 ? barWidth : nil)
            }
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
#endif
