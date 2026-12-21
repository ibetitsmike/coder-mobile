import CoderModels
import Testing
@testable import DesignKit

@Suite("Composer controls")
struct ComposerControlsTests {
    @Test("Bars fill by the value's place in the model's list, zero for none")
    func barsFraction() {
        let all = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
        #expect(EffortBars.fraction(of: "none", in: all) == 0)
        #expect(EffortBars.fraction(of: "max", in: all) == 1)
        #expect(EffortBars.fraction(of: "low", in: all) == 3.0 / 7)
        #expect(EffortBars.fraction(of: "low", in: ["low", "high"]) == 0.5)
        #expect(EffortBars.fraction(of: "high", in: ["high"]) == 1)
        #expect(EffortBars.fraction(of: "turbo", in: ["low", "turbo"]) == 1)
        #expect(EffortBars.fraction(of: "missing", in: ["low"]) == 0)
    }

    @Test("The model chip shows only an effort the selected model lists, and VoiceOver reads name then effort")
    func chipEffort() throws {
        func option(efforts: [String]?) -> ModelSelectorOption {
            ModelSelectorOption(id: "m", provider: "anthropic", providerID: "p", model: "m", displayName: "Opus 5.5", reasoningEfforts: efforts)
        }
        let opus = option(efforts: ["low", "high", "xhigh", "max"])
        let effort = try #require(ModelChipEffort(option: opus, reasoningEffort: "xhigh"))
        #expect(effort.label == "Xhigh")
        #expect(effort.fraction == 0.75)
        #expect(ModelChipLabel.accessibilityValue(title: "Opus 5.5", effort: effort) == "Opus 5.5, Xhigh")
        #expect(ModelChipLabel.accessibilityValue(title: "Opus 5.5", effort: nil) == "Opus 5.5")
        #expect(ModelChipEffort(option: opus, reasoningEffort: "medium") == nil)
        #expect(ModelChipEffort(option: opus, reasoningEffort: nil) == nil)
        #expect(ModelChipEffort(option: option(efforts: nil), reasoningEffort: "high") == nil)
        #expect(ModelChipEffort(option: option(efforts: []), reasoningEffort: "high") == nil)
        #expect(ModelChipEffort(option: nil, reasoningEffort: "high") == nil)
    }

    @Test("The effort moves under the model name from the first accessibility size")
    func chipStacksEffort() {
        #expect(!ModelChipLabel.stacksEffort(at: .xxxLarge))
        #expect(ModelChipLabel.stacksEffort(at: .accessibility1))
        #expect(ModelChipLabel.stacksEffort(at: .accessibility5))
    }
}
