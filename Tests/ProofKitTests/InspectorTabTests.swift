import Testing
@testable import ProofKit

struct InspectorTabTests {
    @Test("The tabs are Looks, Light, Color, Detail and Effects, each with a key of its own")
    func tabsAndKeys() {
        #expect(InspectorTab.allCases.map(\.title) == ["Looks", "Light", "Color", "Detail", "Effects"])
        #expect(InspectorTab.allCases.map(\.key) == ["l", "t", "k", "d", "e"])
        // The keys of Crop, Spot Removal, Masks, the eyedropper, the flags and Swap.
        #expect(Set(InspectorTab.allCases.map(\.key)).isDisjoint(with: ["c", "q", "m", "w", "p", "u", "x"]))
    }

    @Test("The tabs use the iPhone tools' symbols, each a different one")
    func symbols() {
        let symbols = InspectorTab.allCases.map(\.systemImage)
        #expect(symbols.dropLast() == [PhoneTool.looks, .light, .color, .finish].map(\.systemImage)[...])
        #expect(Set(symbols).count == symbols.count)
    }

    @Test("Every section is in exactly one tab, and every slider but Transform's is in one of them")
    func everyControlOnce() {
        let sections = InspectorTab.allCases.flatMap(\.sections)
        #expect(sections.count == Set(sections).count)
        #expect(Set(sections) == Set(PhoneToolSection.allCases))
        let sliders = sections.flatMap(\.adjustments)
        #expect(sliders.count == Set(sliders).count)
        #expect(Set(sliders).union(PhoneTool.crop.adjustments) == Set(PhoneAdjustment.allCases))
    }
}
