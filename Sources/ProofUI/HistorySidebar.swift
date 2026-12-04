import ProofKit
import SwiftUI

/// The photo's History panel in Edit (#56): each change since it was opened, newest first, with
/// Original at the bottom and Opened above it when the photo already had an edit. Clicking a step
/// shows the photo as it was then, as Undo and Redo do. The steps last until Proof quits, as undo
/// does; they aren't saved with the edit. Original is there after a restart too.
public struct HistorySidebar: View {
    let library: Library

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        let history = library.selectedEdit?.history
        let steps = Array((history?.steps ?? []).enumerated()).reversed()
        #if os(macOS)
        List(selection: Binding(get: { history?.currentIndex },
                                set: { if let index = $0 { library.goToHistoryStep(index) } })) {
            Section("History") { rows(steps, current: history?.currentIndex) }
        }
        // The same plain color as the folder sidebar.
        .scrollContentBackground(.hidden)
        .background(Color.interfaceBackground.ignoresSafeArea())
        .disabled(library.isCropping)
        #else
        // In a sheet or popover whose title already names it. A checkmark marks the step the photo
        // shows, as a choice in Settings is marked, and a tap on another step goes back to it.
        List {
            Section {
                ForEach(steps, id: \.offset) { index, step in
                    stepButton(step.label, index: index, current: history?.currentIndex ?? 0)
                }
            } footer: {
                Text("Steps above the checkmark come back with Redo. A new change removes them.")
            }
            .listRowBackground(Color(white: InspectorCard<EmptyView>.sheetFillGray))
        }
        .scrollContentBackground(.hidden)
        .background(Color.sheetBackground.ignoresSafeArea())
        // The other tool sheets' space below the bar, in place of the grouped list's larger one.
        .contentMargins(.top, GroupedStyle.sheetTopMargin, for: .scrollContent)
        .softTopScrollEdge()
        .disabled(library.isCropping)
        #endif
    }

    #if !os(macOS)
    private func stepButton(_ label: String, index: Int, current: Int) -> some View {
        Button { library.goToHistoryStep(index) } label: {
            HStack {
                Text(label)
                    .monospacedDigit()
                    // Steps after the one shown are what Redo brings back.
                    .foregroundStyle(index > current ? .secondary : .primary)
                Spacer()
                if index == current {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.highlight)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(index == current ? .isSelected : [])
    }
    #endif

    private func rows(_ steps: ReversedCollection<[(offset: Int, element: EditHistory.Step)]>, current: Int?) -> some View {
        ForEach(steps, id: \.offset) { index, step in
            Text(step.label)
                .monospacedDigit()
                // Steps after the one shown are what Redo brings back, and a new change drops them.
                .foregroundStyle(index > current ?? 0 ? .secondary : .primary)
                .tag(index)
        }
    }

    /// How many rows the panel lists, so a popover can fit its height to them.
    public static func rowCount(for library: Library) -> Int {
        library.selectedEdit?.history.steps.count ?? 0
    }
}
