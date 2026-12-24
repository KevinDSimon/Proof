import ProofKit
import SwiftUI

/// One group of the inspector as a card, with its title just above it in the grouped style of
/// Apple's lists (#470). Reset, an optional switch and an `accessory` such as Auto sit across from
/// the title; turning the switch off closes the card. Where `showsCardControls` is false, as in a
/// mask's adjustments on the Mac, the card has no Reset or switch (#535).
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
    var canReset = false
    var reset: (() -> Void)?
    /// A control at the trailing end of the title's row.
    var accessory: AnyView?
    @ViewBuilder var content: () -> Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isInspectorSheet) private var isInspectorSheet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showsCardControls) private var showsCardControls

    public init(title: String? = nil, isOn: Binding<Bool>? = nil, canReset: Bool = false,
                reset: (() -> Void)? = nil, accessory: AnyView? = nil,
                @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.isOn = isOn
        self.canReset = canReset
        self.reset = reset
        self.accessory = accessory
        self.content = content
    }

    public var body: some View {
        let showsContent = !showsCardControls || isOn?.wrappedValue ?? true
        VStack(alignment: .leading, spacing: GroupedStyle.headingSpacing) {
            if let title {
                header(title)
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

    @ViewBuilder private func header(_ title: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            // At the accessibility text sizes the title takes its own line, with the controls
            // under it, since they don't fit across the card.
            VStack(alignment: .leading, spacing: 8) {
                Text(title).groupHeading()
                if hasControls {
                    HStack(spacing: 8) {
                        Spacer()
                        headerControls(title)
                    }
                }
            }
        } else {
            HStack(spacing: Self.headerSpacing) {
                Text(title)
                    .groupHeading()
                    .lineLimit(hasControls ? 1 : nil)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                headerControls(title)
            }
        }
    }

    private var hasControls: Bool {
        accessory != nil || (showsCardControls && (reset != nil || isOn != nil))
    }

    @ViewBuilder private func headerControls(_ title: String) -> some View {
        accessory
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
                                            }
                                        }))
                .toggleStyle(.switch)
                // Without a tint the switch is white either way, and on and off are hard
                // to tell apart.
                .tint(.highlight)
                .labelsHidden()
                .help(isOn.wrappedValue ? "Turn off" : "Turn on")
                .accessibilityLabel(title)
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

/// A switch at the card's trailing edge with its name ahead of it, and a spinner beside it while
/// `isBusy`.
struct InspectorSwitch: View {
    let title: String
    let isOn: Binding<Bool>
    let isBusy: Bool
    let help: String

    init(_ title: String, isOn: Binding<Bool>, isBusy: Bool = false, help: String) {
        self.title = title
        self.isOn = isOn
        self.isBusy = isBusy
        self.help = help
    }

    var body: some View {
        HStack {
            Text(title)
                .inspectorLabelStyle()
                .accessibilityHidden(true)
            Spacer()
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Measuring")
            }
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                // The highlight, as every switch is.
                .tint(.highlight)
                .labelsHidden()
        }
        .help(help)
    }
}

public extension EnvironmentValues {
    /// Whether cards show their switch and Reset. The Mac's mask adjustments have neither: a
    /// slider resets with a double-click (#535).
    @Entry var showsCardControls = true
}

/// The inspector's cards in a scrolling column on the interface's dark gray, 16 pt from every edge,
/// with the grouped style's space between them. A `header` stays in place above them as they scroll.
public struct InspectorPanel<Header: View, Content: View>: View {
    /// Says which content shows; a change starts the new content at its top.
    var contentID: AnyHashable?
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content
    @Environment(\.isInspectorSheet) private var isInspectorSheet

    public init(contentID: AnyHashable? = nil, @ViewBuilder header: @escaping () -> Header,
                @ViewBuilder content: @escaping () -> Content) {
        self.contentID = contentID
        self.header = header
        self.content = content
    }

    private var hasHeader: Bool { Header.self != EmptyView.self }

    public var body: some View {
        VStack(spacing: 0) {
            if hasHeader {
                header()
                    .padding(.horizontal, 16)
                    .padding(.top, headerTopPadding)
                    .padding(.bottom, 12)
            }
            ScrollView {
                VStack(spacing: InspectorCard<EmptyView>.spacing) {
                    content()
                }
                .padding(16)
                .padding(.top, contentTopPadding)
            }
            .id(contentID)
            #if !os(macOS)
            // On iPad the panel is one column of several under the toolbar, and only it scrolls, so
            // the soft edge's blur of the cards showed over this column alone. The cards stop 16
            // points below the bar instead, level with the photo's margin beside them; the gray
            // behind them still runs under it (decision 0060).
            .scrollEdgeEffectHidden(true, for: .top)
            .clipped()
            .padding(.top, isInspectorSheet || hasHeader ? 0 : 16)
            #endif
        }
        .background((isInspectorSheet ? Color.sheetBackground : Color.interfaceBackground).ignoresSafeArea())
        #if !os(macOS)
        // iOS draws buttons, menus and the cards' headers in the app's accent color, the
        // highlight, which is for small marks of state only (decision 0041). White, not
        // `.primary`: the interface is always dark, and disabled buttons drew `.primary` as a
        // black fill with unreadable text. The switches set their own.
        .tint(.white)
        #endif
    }

    private var headerTopPadding: CGFloat { isInspectorSheet ? 20 : 16 }

    /// Less than the panel's margin where something above the cards already keeps them apart.
    private var contentTopPadding: CGFloat {
        if hasHeader { return -8 }
        #if os(macOS)
        return 0
        #else
        return isInspectorSheet ? 0 : -16
        #endif
    }
}

public extension InspectorPanel where Header == EmptyView {
    init(@ViewBuilder content: @escaping () -> Content) {
        self.init(header: { EmptyView() }, content: content)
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
