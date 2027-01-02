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
        case .chats: String(localized: "Agents")
        case .projects: String(localized: "Projects")
        case .automations: String(localized: "Automations")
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

    func label(needsYou: Int) -> String {
        self == .chats && needsYou > 0 ? "\(title), \(needsYou) needs you" : title
    }
}

extension EnvironmentValues {
    /// The window changes between the phone's bar and the rail, so the figure only changes its place.
    @Entry var isChangingLayout = false
}

/// The figure moves only while its bar shows and the app is in front.
struct FigureLife: ViewModifier {
    let motion: CoderFigureMotion
    let needsYou: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isChangingLayout) private var isChangingLayout

    func body(content: Content) -> some View {
        content
            .onChange(of: reduceMotion, initial: true) { _, value in motion.reduceMotion = value }
            .onChange(of: needsYou, initial: true) { _, value in motion.needsYou = value }
            .onChange(of: scenePhase) { old, new in
                if new == .background { motion.stop() }
                if old == .background, new != .background { motion.standUp() }
            }
            .onAppear {
                motion.reduceMotion = reduceMotion
                motion.needsYou = needsYou
                if isChangingLayout { motion.stop() } else { motion.standUp() }
            }
            .onDisappear { motion.stop() }
    }
}

struct BottomBar: View {
    private static let barEnd: CGFloat = 8
    private static let labelGap: CGFloat = 4
    let tabs: [BottomBarTab]
    let selection: BottomBarTab
    var needsYou = 0
    let motion: CoderFigureMotion
    var isTight = false
    /// Only the figure is left, lower and closer to the edge.
    var isTucked = false
    let onSelect: (BottomBarTab) -> Void

    private var height: CGFloat { isTight ? Self.tightHeight : 72 }
    static let tightHeight: CGFloat = 60

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let layout = Self.layout(width: proxy.size.width, titles: tabs.map(\.title))
            HStack(spacing: 0) {
                Button(action: { motion.tap() }) {
                    figure.frame(width: layout.strip, height: height, alignment: .bottomLeading)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
                ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                    self.tab(tab, index: index, labelSize: layout.label).frame(width: layout.tab, height: height)
                }
            }
            .frame(maxHeight: .infinity)
            .padding(.trailing, Self.barEnd)
        }
        .frame(height: height)
        .clipShape(shape)
        .background {
            shape.fill(CoderColor.surfaceSecondary).overlay {
                if colorScheme == .light { shape.strokeBorder(CoderColor.border, lineWidth: 1) }
            }
        }
        .allowsHitTesting(!isTucked)
        .opacity(isTucked ? 0 : 1)
        .animation(.easeInOut(duration: 0.2), value: isTucked)
        .offset(y: isTucked ? TuckingFigure.tuckedOffset.height : 0)
        .overlay(alignment: .bottomLeading) {
            // The glow has to end at the bar, and the figure may pass its top edge.
            if isTight { TuckingFigure(motion: motion, isTucked: isTucked) }
        }
        .padding(.horizontal, TuckingFigure.leading)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .modifier(FigureLife(motion: motion, needsYou: needsYou > 0))
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    private var figure: some View {
        CoderFigure(pose: motion.pose)
            .frame(width: 96, height: 72)
            .scaleEffect(isTight ? TuckingFigure.scale : 1, anchor: .bottomLeading)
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
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(.large)
        .accessibilityLabel(Text(verbatim: tab.label(needsYou: needsYou)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Label(tab.title, systemImage: tab.systemImage)
        }
    }
}

/// The figure of the low bar, which can look over the lower edge of the screen without the bar.
struct TuckingFigure: View {
    static let scale: CGFloat = 1.05
    /// The bar's place on the screen, from which the figure moves.
    static let leading: CGFloat = 16
    static let bottom: CGFloat = 20
    static let tuckedOffset = CGSize(width: -14, height: 46)
    /// What shows above the screen's edge, also while a chat needs the user.
    static let tuckedHeight: CGFloat = 60

    let motion: CoderFigureMotion
    var isTucked = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let glow: Color = colorScheme == .dark ? .white : .black
        CoderFigure(pose: motion.pose, hasGlow: false)
            .frame(width: 96, height: 72)
            .scaleEffect(Self.scale, anchor: .bottomLeading)
            .frame(height: BottomBar.tightHeight, alignment: .bottomLeading)
            .clipShape(OpenTop(cornerRadius: 16))
            // Without the bar the glow has no edge to end at. A black figure needs it on a dark page.
            .shadow(color: glow.opacity(isTucked ? (colorScheme == .dark ? 0.2 : 0.1) : 0), radius: 5, x: -3)
            .shadow(color: glow.opacity(isTucked ? (colorScheme == .dark ? 0.25 : 0.12) : 0), radius: 25, x: -14, y: -10)
            .offset(isTucked ? Self.tuckedOffset : .zero)
    }
}

/// The bar's lower left corner, without an edge at the top and the right.
private struct OpenTop: Shape {
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let open = CGRect(x: rect.minX, y: rect.minY - 40, width: rect.width + 40, height: rect.height + 40)
        return UnevenRoundedRectangle(bottomLeadingRadius: cornerRadius, style: .continuous).path(in: open)
    }
}
