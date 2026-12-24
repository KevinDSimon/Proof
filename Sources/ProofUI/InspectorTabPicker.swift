import ProofKit
import SwiftUI

/// The inspector's tabs (#605): the system's segmented control with the iPhone tools' symbols.
/// VoiceOver reads each tab's name, and on the Mac the pointer shows it with the tab's key.
struct InspectorTabPicker: View {
    let library: Library

    var body: some View {
        Picker("Adjustments", selection: Binding(get: { library.inspectorTab }, set: { library.inspectorTab = $0 })) {
            ForEach(InspectorTab.allCases) { tab in
                Label(tab.title, systemImage: tab.systemImage)
                    .help("\(tab.title) (\(tab.key.uppercased()))")
                    .tag(tab)
            }
        }
        .labelStyle(.iconOnly)
        .segmentedPicker()
        .labelsHidden()
        .buttonSizing(.flexible)
        .frame(maxWidth: .infinity)
    }
}

/// The tabs in the menu bar, under View, with their keys. They work while the photo is edited with
/// no tool open, and show the inspector if it is hidden.
public struct InspectorTabMenuItems: View {
    let library: Library

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        ForEach(InspectorTab.allCases) { tab in
            Toggle(tab.title, isOn: Binding(get: { library.canShowInspectorTab && library.inspectorTab == tab },
                                            set: { _ in library.show(tab) }))
                .keyboardShortcut(KeyEquivalent(tab.key), modifiers: [])
        }
        .disabled(!library.canShowInspectorTab)
    }
}
