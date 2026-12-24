/// The tabs of the Mac and iPad inspector (#605, decision 0098), which show one group of
/// adjustments at a time. They are the iPhone's tools, with its Finish split into Detail and
/// Effects; Transform is in the crop tool, as on iPhone.
public enum InspectorTab: String, CaseIterable, Identifiable, Sendable {
    case looks, light, color, detail, effects

    public var id: Self { self }

    public var title: String {
        switch self {
        case .looks: "Looks"
        case .light: "Light"
        case .color: "Color"
        case .detail: "Detail"
        case .effects: "Effects"
        }
    }

    /// The SF Symbol on the tab: the iPhone tool's where the tab has one, Finish's for Detail, and
    /// dots like film grain for Effects.
    public var systemImage: String {
        switch self {
        case .looks: PhoneTool.looks.systemImage
        case .light: PhoneTool.light.systemImage
        case .color: PhoneTool.color.systemImage
        case .detail: PhoneTool.finish.systemImage
        case .effects: "aqi.medium"
        }
    }

    /// The key that shows the tab. T and K, since L is Looks's and C opens the crop tool.
    public var key: Character {
        switch self {
        case .looks: "l"
        case .light: "t"
        case .color: "k"
        case .detail: "d"
        case .effects: "e"
        }
    }

    /// The iPhone's sections whose controls the tab shows. Looks has none: it shows the films.
    public var sections: [PhoneToolSection] {
        switch self {
        case .looks: []
        case .light: [.tone, .curve]
        case .color: [.basic, .selectiveColor]
        case .detail: [.detail]
        case .effects: [.effects]
        }
    }
}
