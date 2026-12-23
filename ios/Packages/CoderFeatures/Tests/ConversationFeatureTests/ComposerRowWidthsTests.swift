import CoderModels
import CoreGraphics
import DesignKit
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import ConversationFeature

/// The composer row's width rules (`ComposerRowWidths`): only the model
/// chip shrinks, never past its cap on one row or below its minimum, and
/// a chip that wraps moves to a row of its own
/// before it would truncate (composer brief SPEC 3 and 10).
struct ComposerRowWidthsTests {
    typealias Item = ComposerRowWidths.Item

    private let plus = Item(width: 34)
    private let ring = Item(width: 22)
    private let mic = Item(width: 34)
    private let send = Item(width: 34)

    private func chip(_ width: CGFloat, minimum: CGFloat = 64) -> Item {
        Item(width: width, shrinks: ComposerShrinkLimits(floor: minimum, minimum: minimum), wraps: true)
    }

    private func mcp(_ width: CGFloat) -> Item {
        Item(width: width, wraps: true)
    }

    private func oneRow(_ total: CGFloat, chip: Item) -> ComposerRowWidths {
        ComposerRowWidths.resolve(
            total: total, isOneRow: true, hasText: true,
            leading: [plus], trailing: [chip, mcp(78), ring, mic, send]
        )
    }

    @Test func shortNameKeepsItsWidthOnOneRow() {
        let widths = oneRow(756, chip: chip(90))
        #expect(widths.trailing == [90, 78, 22, 34, 34])
        // 756 minus plus, the five trailing controls and six gaps.
        let expected: CGFloat = 756 - 34 - 258 - 36
        #expect(widths.text == expected)
    }

    @Test func longNameIsCappedOnOneRow() {
        let widths = oneRow(756, chip: chip(330))
        #expect(widths.trailing[0] == ComposerRowWidths.maxShrinkingWidth)
        // The effort in the chip raises its cap; the name's share is the same.
        let withEffort = Item(width: 400, shrinks: ComposerShrinkLimits(floor: 130, minimum: 130, maximum: 286), wraps: true)
        #expect(oneRow(756, chip: withEffort).trailing[0] == 286)
    }

    @Test func twoRowsDoNotCapTheName() {
        let widths = ComposerRowWidths.resolve(
            total: 900, isOneRow: false, hasText: true,
            leading: [plus, chip(330), mcp(78)], trailing: [ring, mic, send]
        )
        #expect(widths.leading == [34, 330, 78])
        #expect(widths.text == 900)
    }

    @Test func textGivesWayBeforeTheChipGoesBelowItsMinimum() {
        let widths = oneRow(400, chip: chip(330))
        #expect(widths.trailing == [64, 78, 22, 34, 34])
        let expected: CGFloat = 400 - 34 - 232 - 36
        #expect(widths.text == expected)
    }

    @Test func onlyTheModelChipShrinks() {
        let widths = ComposerRowWidths.resolve(
            total: 200, isOneRow: false, hasText: true,
            leading: [plus, Item(width: 330, shrinks: ComposerShrinkLimits(floor: 64, minimum: 64))], trailing: [ring, mic, send]
        )
        #expect(widths.leading == [34, 64])
        #expect(widths.trailing == [22, 34, 34])
        #expect(!widths.wraps)
    }

    @Test func aWrappingChipMovesToItsOwnRowRatherThanTruncate() {
        // An accessibility size: the chips do not fit beside the buttons.
        let widths = ComposerRowWidths.resolve(
            total: 352, isOneRow: false, hasText: true,
            leading: [Item(width: 52), chip(240), mcp(150)], trailing: [Item(width: 34), Item(width: 52), Item(width: 52)]
        )
        #expect(widths.wrapped == [[150]])
        #expect(widths.leading.count == 2)
        let expected: CGFloat = 352 - 52 - 6 - (34 + 52 + 52 + 12) - 6
        #expect(widths.leading[1] == expected)
    }

    @Test func theModelChipWrapsLastAndTakesARowOfItsOwn() {
        // An accessibility size with Plan first on: the chip's minimum
        // does not fit beside the buttons even once the MCP chip has moved.
        let widths = ComposerRowWidths.resolve(
            total: 352, isOneRow: false, hasText: true,
            leading: [Item(width: 48), Item(width: 75), chip(400, minimum: 149), mcp(150)],
            trailing: [Item(width: 31), Item(width: 48), Item(width: 48)]
        )
        #expect(widths.leading == [48, 75])
        #expect(widths.wrapped == [[352], [150]])
    }

    @Test func wrappedControlsShareARowWhenTheyFit() {
        let widths = ComposerRowWidths.resolve(
            total: 352, isOneRow: false, hasText: true,
            leading: [Item(width: 48), Item(width: 75), chip(160, minimum: 149), mcp(150)],
            trailing: [Item(width: 31), Item(width: 48), Item(width: 48)]
        )
        #expect(widths.wrapped == [[160, 150]])
    }

    @Test func aDroppingChipShowsWhileTheModelChipKeepsItsWidth() {
        let widths = ComposerRowWidths.resolve(
            total: 428, isOneRow: false, hasText: false,
            leading: [plus, chip(150), Item(width: 78, drops: true)], trailing: [ring, mic, send]
        )
        #expect(!widths.drops)
        #expect(widths.leading == [34, 150, 78])
    }

    @Test func aDroppingChipLeavesBeforeTheModelChipShrinks() {
        // One point short: the model chip would have to give a point.
        let total: CGFloat = 34 + 150 + 78 + 22 + 34 + 34 + 6 * 5 - 1
        let widths = ComposerRowWidths.resolve(
            total: total, isOneRow: false, hasText: false,
            leading: [plus, chip(150), Item(width: 78, drops: true)], trailing: [ring, mic, send]
        )
        #expect(widths.drops)
        #expect(widths.leading == [34, 150])
        #expect(!widths.wraps)
    }

    @Test func aDroppingChipOnOneRowLeavesBeforeTheTextGivesWay() {
        let leading = [plus]
        let trailing = [chip(150), Item(width: 78, drops: true), ring, mic, send]
        let roomy = ComposerRowWidths.resolve(total: 756, isOneRow: true, hasText: true, leading: leading, trailing: trailing)
        #expect(!roomy.drops)
        #expect(roomy.trailing == [150, 78, 22, 34, 34])
        let short = ComposerRowWidths.resolve(total: 560, isOneRow: true, hasText: true, leading: leading, trailing: trailing)
        #expect(short.drops)
        #expect(short.trailing == [150, 22, 34, 34])
    }

    @Test func aDroppingChipFollowsTheSameRuleAtAccessibilitySizes() {
        let leading = [Item(width: 52), chip(130, minimum: 120), Item(width: 150, drops: true)]
        let trailing = [Item(width: 34), Item(width: 52), Item(width: 52)]
        let phone = ComposerRowWidths.resolve(total: 352, isOneRow: false, hasText: true, leading: leading, trailing: trailing)
        #expect(phone.drops)
        #expect(phone.leading == [52, 130])
        #expect(!phone.wraps)
        let tablet = ComposerRowWidths.resolve(total: 560, isOneRow: false, hasText: true, leading: leading, trailing: trailing)
        #expect(!tablet.drops)
        #expect(tablet.leading == [52, 130, 150])
    }

    @Test func aDroppingControlTakesItsNarrowerFormsBeforeItLeaves() {
        func resolve(_ total: CGFloat) -> ComposerRowWidths {
            ComposerRowWidths.resolve(
                total: total, isOneRow: false, hasText: false,
                leading: [plus, chip(150), Item(width: 90, drops: true, narrowerWidths: [66, 50])], trailing: [ring, mic, send]
            )
        }
        // Everything but the dropping control takes 304 with its gaps.
        #expect(resolve(394).leading == [34, 150, 90])
        #expect(resolve(393).leading == [34, 150, 66])
        #expect(resolve(369).leading == [34, 150, 50])
        #expect(!resolve(354).drops)
        #expect(resolve(353).drops)
        #expect(resolve(353).leading == [34, 150])
    }

    @Test("New chat keeps Add MCPs beside the model and moves mic and Send together only when necessary")
    func newChatActionsWrapTogether() {
        let leading = [plus, chip(280, minimum: 170), Item(width: 110)]
        let actions = [mic, send]
        let exact = ComposerRowWidths.span([34, 170, 110, 34, 34])
        let fits = ComposerRowWidths.resolve(
            total: exact, isOneRow: false, hasText: false, leading: leading, trailing: actions, wrapsTrailing: true
        )
        #expect(!fits.wraps)
        #expect(fits.leading == [34, 170, 110])
        let tight = ComposerRowWidths.resolve(
            total: exact - 1, isOneRow: false, hasText: false, leading: leading, trailing: actions, wrapsTrailing: true
        )
        #expect(tight.trailingBelow)
        #expect(tight.trailing == [34, 34])
        #expect(tight.wrapped.isEmpty)
        #expect(tight.leading == [34, 249, 110])
    }

    @Test func noTextKeepsTheControlsOnOneRow() {
        let widths = ComposerRowWidths.resolve(
            total: 352, isOneRow: false, hasText: false,
            leading: [plus, chip(100), mcp(78)], trailing: [ring, mic, send]
        )
        #expect(!widths.wraps)
        #expect(widths.leading == [34, 100, 78])
    }
}

/// The iPhone 17e (390 pt) composers with real chip widths. The open
/// chat's card is 370 wide and its controls get 344 plus the 8 pt outset
/// under the text, with the plus, context meter, mic and Send at 34, 40, 34
/// and 34. New chat's row is 370 wide, with plus, mic and Send and the MCP
/// pill (two icons) after the model chip. These lock how many characters of a
/// long model name stay visible beside its effort bars (DECISIONS P47).
@MainActor
struct ComposerRowWidths390Tests {
    typealias Item = ComposerRowWidths.Item

    static let longName = "Qwen3.8 235B A22B"
    static let efforts = ["low", "medium", "high", "xhigh"]

    init() { CoderFonts.register() }

    private func width(_ view: some View, proposing proposal: CGFloat = 1000) -> CGFloat {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: proposal, height: 100)).width
    }

    private func label(_ title: String, effort: String?) -> ModelChipLabel {
        let option = ModelSelectorOption(id: "q", provider: "p", providerID: "p", model: "q", displayName: title, reasoningEfforts: Self.efforts)
        return ModelChipLabel(title: title, effort: ModelChipEffort(option: option, reasoningEffort: effort))
    }

    /// The model chip as `ComposerRowLayout` measures it.
    private func modelChip(_ name: String = longName, effort: String?) -> Item {
        let chip = label(name, effort: effort)
        let kept = width(chip, proposing: 0)
        let name = ComposerModelChip.minimumNameWidth
        return Item(
            width: width(chip),
            shrinks: ComposerShrinkLimits(floor: kept + name, minimum: kept + name, maximum: kept + ComposerModelChip.maximumNameWidth),
            wraps: true
        )
    }

    private func mcpChip(servers count: Int, icons: Int = MCPChipLabel.maximumIcons) -> some View {
        let servers = (0..<count).map { index in
            try! JSONDecoder().decode(MCPServerConfig.self, from: Data("""
            {"id": "\(index)", "organization_id": "o", "display_name": "GitHub", "slug": "github", "description": "", "icon_url": "",
             "transport": "streamable_http", "url": "https://mcp.example.com", "auth_type": "none", "availability": "default_on",
             "enabled": true, "model_intent": false, "allow_in_plan_mode": false, "auth_connected": false,
             "created_at": "2026-06-15T11:00:00Z", "updated_at": "2026-06-15T11:00:00Z"}
            """.utf8))
        }
        return MCPChipLabel(active: servers, icons: icons).composerChip().fixedSize()
    }

    private var mcpChip: Item {
        Item(width: width(mcpChip(servers: 2)))
    }

    /// The open chat's controls under the text in a phone of this width:
    /// the card is 20 narrower, its padding takes 26, and the controls
    /// start 8 left of the text.
    private func openChat(width: CGFloat, name: String = longName, effort: String?) -> ComposerRowWidths {
        let leading = [Item(width: ComposerMetrics.roundButton), modelChip(name, effort: effort), Item(width: mcpChip.width, drops: true, narrowerWidths: [self.width(mcpChip(servers: 2, icons: 1))])]
        let trailing = [ComposerMetrics.contextMeter, ComposerMetrics.roundButton, ComposerMetrics.roundButton].map { Item(width: $0) }
        return ComposerRowWidths.resolve(total: width - 38, isOneRow: false, hasText: false, leading: leading, trailing: trailing)
    }

    /// The width the row leaves the model chip, and whether a chip had to
    /// move to a row of its own.
    private func chipWidth(effort: String?, planFirst: Bool, newChat: Bool) -> (width: CGFloat, wraps: Bool) {
        var leading = [Item(width: ComposerMetrics.roundButton)]
        if planFirst { leading.append(Item(width: ComposerMetrics.chipHeight)) }
        leading.append(modelChip(effort: effort))
        // Open chat's MCP chip drops before the name truncates.
        leading.append(newChat ? mcpChip : Item(width: mcpChip.width, drops: true))
        let trailing = (newChat ? [ComposerMetrics.roundButton] : [ComposerMetrics.contextMeter, ComposerMetrics.roundButton])
            .map { Item(width: $0) } + [Item(width: ComposerMetrics.roundButton)]
        let widths = ComposerRowWidths.resolve(
            total: newChat ? 370 : 344 + 8, isOneRow: false, hasText: !newChat,
            leading: leading, trailing: trailing, wrapsTrailing: newChat
        )
        if newChat {
            #expect(widths.leading.last == mcpChip.width)
            #expect(widths.wrapped.isEmpty)
        }
        return (widths.leading[planFirst ? 2 : 1], widths.wraps)
    }

    /// The longest prefix of the name that fits the chip with an ellipsis
    /// beside the whole effort.
    private func visibleCharacters(in chip: CGFloat, effort: String?) -> Int {
        let name = Array(Self.longName)
        return (0...name.count).last { count in
            let title = count == name.count ? Self.longName : String(name.prefix(count)) + "\u{2026}"
            // Within half a point, so 2x and 3x screens round alike.
            return width(label(title, effort: effort)) <= chip + 0.5
        } ?? 0
    }

    @Test(
        "A 17 character name keeps this many characters at 390 pt beside its effort",
        arguments: [
            ("high", false, false, 14, false), (nil, false, false, 17, false), ("high", true, false, 9, false),
            ("high", false, true, 14, false), (nil, false, true, 17, false), ("high", true, true, 9, false),
        ] as [(String?, Bool, Bool, Int, Bool)]
    )
    func longNameAt390(effort: String?, planFirst: Bool, newChat: Bool, characters: Int, wraps: Bool) {
        let chip = chipWidth(effort: effort, planFirst: planFirst, newChat: newChat)
        #expect(chip.wraps == wraps)
        #expect(visibleCharacters(in: chip.width, effort: effort) == characters)
    }

    @Test("The MCP pill grows by an icon up to three, then by the count of the rest")
    func mcpPillWidths() {
        let widths = (1...5).map { width(mcpChip(servers: $0)) }
        #expect(abs(widths[1] - widths[0] - 24) < 1)
        #expect(abs(widths[2] - widths[1] - 24) < 1)
        #expect(widths[3] > widths[2])
        #expect(abs(widths[4] - widths[3]) < 4)
    }

    @Test("The MCP pill shows beside Opus 5.5 from a phone's width", arguments: [390, 466, 744, 820] as [CGFloat])
    func mcpChipWithRoom(width: CGFloat) {
        let widths = openChat(width: width, name: "Opus 5.5", effort: "xhigh")
        #expect(!widths.drops)
        let pill = width == 390 ? self.width(mcpChip(servers: 2, icons: 1)) : mcpChip.width
        #expect(widths.leading == [ComposerMetrics.roundButton, modelChip("Opus 5.5", effort: "xhigh").width, pill])
        #expect(widths.trailing[0] == ComposerMetrics.contextMeter)
    }

    @Test("At 390 pt a long name keeps its width and the MCP chip drops", arguments: ["high", "xhigh"])
    func mcpChipDropsForALongName(effort: String) {
        let widths = openChat(width: 390, effort: effort)
        #expect(widths.drops)
        #expect(widths.leading.count == 2)
        #expect(!widths.wraps)
        #expect(widths.trailing[0] == ComposerMetrics.contextMeter)
    }
}
