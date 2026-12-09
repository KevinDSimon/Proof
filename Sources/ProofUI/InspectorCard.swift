import ProofKit
import SwiftUI

/// One group of the inspector as a card, with its title just above it in the grouped style of
/// Apple's lists (#470). Reset and an optional switch sit across from the title; turning the switch
/// off closes the card, and what that means for the photo is up to the caller. Where
/// `showsCardControls` is false, as in the Mac's adjustments, the card has neither and always shows
/// its controls (#535). In a panel that sets
/// `foldedCards`, or given `isExpanded`, a titled card also has a disclosure arrow that folds it.
/// The cards are laid out by hand rather than as a grouped `Form`, which on macOS removes the
/// filled background from pop-up buttons inside it.
public struct InspectorCard<Content: View>: View {
    /// Space between cards: one card's bottom and the next card's title.
    public static var spacing: CGFloat { GroupedStyle.groupSpacing }
    /// Space between the controls inside a card.
    public static var controlSpacing: CGFloat { GroupedStyle.rowSpacing }
    public static var padding: CGFloat { 16 }
    #if os(macOS)
    static var headerSpacing: CGFloat { 8 }
    #else
    /// Closer on iOS, where iPadOS keeps the inspector narrow and the title needs the room (#335).
    static var headerSpacing: CGFloat { 4 }
    #endif
    /// About the grouped form's cards on macOS 26, which these replace.
    public static var cornerRadius: CGFloat { 14 }
    /// The names of controls inside a card: between the primary and secondary label colors, which
    /// macOS has no stop for, so the names read clearly without competing with the values.
    public static var labelColor: Color { Color.primary.opacity(0.75) }

    var title: String?
    var isOn: Binding<Bool>?
    /// Whether the switch can be used. It always shows, so the cards' switches stay in one column,
    /// and is dimmed while the card has nothing to turn off (#473).
    var canSwitch = true
    var canReset = false
    var reset: (() -> Void)?
    /// Folds the card by this binding rather than by the panel's `foldedCards`.
    var isExpanded: Binding<Bool>?
    @ViewBuilder var content: () -> Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isInspectorSheet) private var isInspectorSheet
    @Environment(\.foldedCards) private var foldedCards
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showsCardControls) private var showsCardControls

    public init(title: String? = nil, isOn: Binding<Bool>? = nil, canSwitch: Bool = true, canReset: Bool = false,
                reset: (() -> Void)? = nil, isExpanded: Binding<Bool>? = nil,
                @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.isOn = isOn
        self.canSwitch = canSwitch
        self.canReset = canReset
        self.reset = reset
        self.isExpanded = isExpanded
        self.content = content
    }

    public var body: some View {
        let expanded = expandedBinding
        let showsContent = (expanded?.wrappedValue ?? true) && (!showsCardControls || isOn?.wrappedValue ?? true)
        VStack(alignment: .leading, spacing: GroupedStyle.headingSpacing) {
            if let title {
                header(title, expanded: expanded)
                    // Lined up with the controls inside the card, as a grouped list's headings are.
                    .padding(.horizontal, Self.padding)
            }
            if showsContent {
                VStack(alignment: .leading, spacing: Self.controlSpacing) {
                    content()
                }
                .padding(Self.padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .fill(Color(white: isInspectorSheet ? Self.sheetFillGray : Self.fillGray(for: colorScheme))))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Whether the card is open, for a titled card that folds; `nil` for one that doesn't.
    private var expandedBinding: Binding<Bool>? {
        #if os(macOS)
        // On the Mac every card stays open; the inspector scrolls instead (#473).
        return nil
        #else
        if let isExpanded { return isExpanded }
        guard let title, let foldedCards else { return nil }
        // It folds the card apart from the switch; unfolding a card that is off turns it on,
        // since an off card shows nothing.
        return Binding(
            get: { foldedCards.wrappedValue.isExpanded(title, isOn: isOn?.wrappedValue ?? true) },
            set: { expanded in
                foldedCards.wrappedValue.setFolded(title, !expanded)
                if expanded { isOn?.wrappedValue = true }
            })
        #endif
    }

    /// A click anywhere in the row but Reset and the switch folds a card that folds, so the title
    /// and the space beside it fold the card as well as the small arrow does.
    private func header(_ title: String, expanded: Binding<Bool>?) -> some View {
        let fold = expanded.map { expanded in
            { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { expanded.wrappedValue.toggle() } }
        }
        return Group {
            if !showsCardControls {
                // The title alone, which may wrap at the larger text sizes with nothing beside it.
                headerTitle(title, expanded: expanded, fold: fold)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if dynamicTypeSize.isAccessibilitySize {
                // At the accessibility text sizes the title takes its own line, with Reset and the
                // switch under it, since the three don't fit across the card.
                VStack(alignment: .leading, spacing: 8) {
                    headerTitle(title, expanded: expanded, fold: fold)
                    HStack(spacing: 8) {
                        Spacer()
                        headerControls(title)
                    }
                }
            } else {
                HStack(spacing: Self.headerSpacing) {
                    headerTitle(title, expanded: expanded, fold: fold)
                        // One line, ahead of the buttons, so "White Balance" doesn't wrap beside Reset.
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    headerControls(title)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { fold?() }
    }

    private func headerTitle(_ title: String, expanded: Binding<Bool>?, fold: (() -> Void)?) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .groupHeading()
            if let expanded, let fold {
                // The disclosure arrow, after the title as in the Finder's sidebar sections.
                Button(action: fold) {
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
                        .minimumTouchTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
                .accessibilityHint(expanded.wrappedValue ? "Hides these controls" : "Shows these controls")
            }
        }
    }

    @ViewBuilder private func headerControls(_ title: String) -> some View {
        if showsCardControls {
            switchAndReset(title)
        }
    }

    @ViewBuilder private func switchAndReset(_ title: String) -> some View {
        if let reset {
            Group {
            #if os(macOS)
            // A bordered button, so it reads as a control beside the title and the switch.
            Button("Reset", action: reset)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            #else
            // An icon, so the title keeps the room in the iPad's narrow inspector, whose width
            // iPadOS sets (#335).
            Button("Reset", systemImage: "arrow.counterclockwise", action: reset)
                .labelStyle(.iconOnly)
                .buttonStyle(ResetButtonStyle())
                // Its 44-point tap area ends where the switch begins, so a tap meant for one
                // doesn't land on the other.
                .padding(.trailing, 8)
            #endif
            }
                .fixedSize()
                // Always shown, dimmed while the card has no changes, as its switch is (#473).
                .disabled(!canReset)
                .accessibilityLabel("Reset \(title)")
        }
        if let isOn {
            Toggle(title, isOn: Binding(get: { isOn.wrappedValue },
                                        set: { value in
                                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                                isOn.wrappedValue = value
                                                // Turning a card on opens it, so its controls show.
                                                if value { foldedCards?.wrappedValue.setFolded(title, false) }
                                            }
                                        }))
                .toggleStyle(.switch)
                // Without a tint the switch is white either way, and on and off are hard
                // to tell apart.
                .tint(.highlight)
                .labelsHidden()
                .help(!canSwitch ? "Nothing to turn off until these settings change"
                      : isOn.wrappedValue ? "Turn off to see the photo without these adjustments" : "Turn on")
                .accessibilityLabel(title)
                .disabled(!canSwitch)
        }
    }

    /// The card's gray, a step lighter than the canvas in the dark appearance and darker in the light.
    /// Neutral grays match in Display P3 and sRGB, like the canvas's own.
    nonisolated public static func fillGray(for colorScheme: ColorScheme) -> Double {
        colorScheme == .dark ? 0.18 : 0.95
    }

    /// The card's gray in the iPhone sheet: a step darker than the sheet, and a little lighter
    /// than the canvas, so the cards don't read as holes in it.
    static var sheetFillGray: Double { 0.15 }
}

/// A control with its name above it, as the sliders have theirs, so every name in a card starts
/// at the same edge and reads down one column. `status` sits at the end of the name's line, such
/// as a spinner or a short note, so it never adds a line and moves what follows.
public struct InspectorField<Content: View, Status: View>: View {
    let title: String
    @ViewBuilder var status: () -> Status
    @ViewBuilder var content: () -> Content

    public init(_ title: String, @ViewBuilder status: @escaping () -> Status = { EmptyView() },
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.status = status
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .inspectorLabelStyle()
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                status()
                    .foregroundStyle(.secondary)
                    .controlSize(.small)
            }
            content()
        }
    }
}

public extension EnvironmentValues {
    /// Which cards are folded, for a panel whose titled cards can fold; `nil` where they can't.
    @Entry var foldedCards: Binding<FoldedCards>? = nil
    /// Whether cards show their switch and Reset. The Mac's adjustments have neither: a slider
    /// resets with a double-click, the photo with Revert to Original, and a change to a card an
    /// edit switched off switches it back on (#535).
    @Entry var showsCardControls = true
}

public extension Library {
    /// A card's switch for `group`.
    func isOnBinding(_ group: AdjustmentGroup) -> Binding<Bool> {
        Binding(get: { self.isOn(group) }, set: { self.setOn(group, $0) })
    }

    /// Whether the card of `groups` can use its switch: while any of them has changes or is off.
    func showsSwitch(_ groups: AdjustmentGroup...) -> Bool {
        guard let recipe = selectedEdit?.recipe else { return false }
        return groups.contains { recipe.showsSwitch(for: $0) }
    }
}

/// The inspector's cards in a scrolling column on the interface's dark gray, 16 pt from every edge,
/// with the grouped style's space between them.
public struct InspectorPanel<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.isInspectorSheet) private var isInspectorSheet

    public init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: InspectorCard<EmptyView>.spacing) {
                content()
            }
            .padding(16)
            #if !os(macOS)
            .padding(.top, isInspectorSheet ? 0 : -16)
            #endif
        }
        #if !os(macOS)
        // On iPad the panel is one column of several under the toolbar, and only it scrolls, so
        // the soft edge's blur of the cards showed over this column alone. The cards stop 16
        // points below the bar instead, level with the photo's margin beside them; the gray
        // behind them still runs under it (decision 0060).
        .scrollEdgeEffectHidden(true, for: .top)
        .clipped()
        .padding(.top, isInspectorSheet ? 0 : 16)
        #endif
        .background((isInspectorSheet ? Color.sheetBackground : Color.interfaceBackground).ignoresSafeArea())
        #if !os(macOS)
        // iOS draws buttons, menus and the cards' headers in the app's accent color, the
        // highlight, which is for small marks of state only (decision 0041). White, not
        // `.primary`: the interface is always dark, and disabled buttons drew `.primary` as a
        // black fill with unreadable text. The switches set their own.
        .tint(.white)
        #endif
    }
}

#if !os(macOS)
/// The cards' Reset icon on iOS.
private struct ResetButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            // Dimmed while the card has no changes, as a system button is when disabled.
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .opacity(configuration.isPressed ? 0.5 : 1)
            .minimumTouchTarget()
    }
}
#endif

public extension EnvironmentValues {
    /// Whether the inspector is a sheet below the photo, as on iPhone. There the panel and the
    /// cards swap grays: the sheet takes the cards' lighter gray, so it stands apart from the
    /// canvas above it, and the cards a darker gray near the canvas's.
    @Entry var isInspectorSheet = false
}
