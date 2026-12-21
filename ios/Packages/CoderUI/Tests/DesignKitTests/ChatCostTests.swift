import Testing
@testable import DesignKit

@Suite("Chat cost")
struct ChatCostTests {
    @Test("formatCostMicros matches site/src/utils/currency.ts")
    func formatting() {
        #expect(formatCostMicros(0) == "$0.00")
        #expect(formatCostMicros(1_234_567) == "$1.23")
        #expect(formatCostMicros(1_234_567_890) == "$1,234.57")
        #expect(formatCostMicros(5000) == "$0.0050")
        #expect(formatCostMicros(9999) == "$0.01")
        #expect(formatCostMicros(-5000) == "-$0.0050")
        #expect(formatCostMicros(-1_234_567) == "-$1.23")
    }

    @Test("formatBudgetUSD shows cents only when the amount has them")
    func budgetFormatting() {
        #expect(formatBudgetUSD(0) == "$0")
        #expect(formatBudgetUSD(3_000_000) == "$3")
        #expect(formatBudgetUSD(12_500_000) == "$12.5")
        #expect(formatBudgetUSD(12_345_678) == "$12.35")
        #expect(formatBudgetUSD(1_345_000_000) == "$1,345")
    }

    @Test("The cost note texts match ChatCostTooltip.tsx")
    func noteTexts() {
        #expect(ChatCostNote(unpricedRequestCount: 0) == .estimated)
        #expect(ChatCostNote.estimated.accessibilityLabel == "About this cost")
        #expect(ChatCostNote.estimated.message == "Estimated. Updates in increments and may lag slightly.")
        let one = ChatCostNote(unpricedRequestCount: 1)
        #expect(one.accessibilityLabel == "Cost incomplete")
        #expect(one.message == "1 request used a model without configured pricing, so cost may be underreported.")
        #expect(ChatCostNote(unpricedRequestCount: 3).message
            == "3 requests used a model without configured pricing, so cost may be underreported.")
    }
}
