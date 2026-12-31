import DesignKit
import SwiftUI

enum BottomBarTab: CaseIterable {
    case chats, projects, automations, workspaces

    var id: SignedInShell.TabID {
        switch self {
        case .chats: .agents
        case .projects: .projects
        case .automations: .automations
        case .workspaces: .workspaces
        }
    }

    var title: String {
        switch self {
        case .chats: String(localized: "Chats")
        case .projects: String(localized: "Projects")
        case .automations: String(localized: "Automate")
        case .workspaces: String(localized: "Workspaces")
        }
    }

    var systemImage: String {
        switch self {
        case .chats: "bubble.left.and.bubble.right"
        case .projects: "folder"
        case .automations: "calendar.badge.clock"
        case .workspaces: "display"
        }
    }
}

struct BottomBar: View {
    private static let barEnd: CGFloat = 8
    private static let labelGap: CGFloat = 4
    let tabs: [BottomBarTab]
    let selection: BottomBarTab
    var needsYou = 0
    let motion: CoderFigureMotion
    let onSelect: (BottomBarTab) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return GeometryReader { proxy in
            let layout = Self.layout(width: proxy.size.width, titles: tabs.map(\.title))
            return HStack(spacing: 0) {
                Button(action: { motion.tap() }) {
                    CoderFigure(pose: motion.pose).frame(width: 96, height: 72)
                        .frame(width: layout.strip, alignment: .leading)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
                ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                    self.tab(tab, index: index, labelSize: layout.label).frame(width: layout.tab, height: 72)
                }
            }
            .frame(maxHeight: .infinity)
            .padding(.trailing, Self.barEnd)
        }
        .frame(height: 72)
        .clipShape(shape)
        .background {
            shape.fill(CoderColor.surfaceSecondary).overlay {
                if colorScheme == .light { shape.strokeBorder(CoderColor.border, lineWidth: 1) }
            }
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .onChange(of: reduceMotion, initial: true) { _, value in motion.reduceMotion = value }
        .onChange(of: needsYou > 0, initial: true) { _, value in motion.needsYou = value }
        .onChange(of: scenePhase) { old, new in
            if new == .background { motion.stop() }
            if old == .background, new != .background { motion.standUp() }
        }
        .onAppear {
            motion.reduceMotion = reduceMotion
            motion.standUp()
        }
        .onDisappear { motion.stop() }
    }

    private static func titleWidth(_ titles: [String], size: CGFloat) -> CGFloat {
        titles.map {
            ($0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .semibold)]).width
        }.reduce(0, max)
    }

    // The strip beside the figure shrinks before the labels do; all labels share one size.
    // Android has the same rule (HomeBar.kt).
    static func layout(width: CGFloat, titles: [String]) -> (strip: CGFloat, tab: CGFloat, label: CGFloat) {
        let widest = titleWidth(titles, size: 11)
        let count = CGFloat(titles.count)
        let strip = min(96, max(76, width - barEnd - count * (widest + labelGap)))
        let tab = (width - barEnd - strip) / count
        let label = stride(from: 11, through: 7, by: -0.1).first { titleWidth(titles, size: $0) <= tab - labelGap } ?? 7
        return (strip, tab, label)
    }

    static func look(at index: Int, of count: Int) -> CGFloat {
        0.4 + 0.6 * CGFloat(index) / CGFloat(count - 1)
    }

    private func tab(_ tab: BottomBarTab, index: Int, labelSize: CGFloat) -> some View {
        let selected = tab == selection
        let label = tab == .chats && needsYou > 0 ? "\(tab.title), \(needsYou) needs you" : tab.title
        return Button {
            motion.look(Self.look(at: index, of: tabs.count))
            onSelect(tab)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.systemImage).frame(height: 22)
                Text(verbatim: tab.title)
                    .font(.system(size: labelSize, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(selected ? CoderColor.contentPrimary : CoderColor.contentSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(.large)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Label(tab.title, systemImage: tab.systemImage)
        }
    }
}
