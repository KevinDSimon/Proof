import AppKit
import SwiftUI

/// Keeps the inspector below the toolbar rather than beside the photo's column under it, so the
/// toolbar is one bar with one dividing line across the window (#431). Running up under the
/// toolbar, the inspector gave its part of the bar its own gray and no line, and its divider
/// cut through the bar. SwiftUI's `.inspector` has no setting for this, so it is set on the
/// split view item AppKit makes for it, each time a split view in the window lays out again,
/// since the item is made anew when the inspector's content changes.
///
/// Edit only. Browse's Info panel keeps the split bar: there the item is made at launch, and
/// AppKit ignores the setting on an item it already has, so the bar would change only after a
/// visit to Edit.
struct InspectorBelowToolbar: NSViewRepresentable {
    let isEditing: Bool
    /// Whether the inspector is shown. A change here checks the items too.
    let isInspectorShown: Bool

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ nsView: Watcher, context: Context) {
        nsView.isActive = isEditing
        // After SwiftUI has made the item, and again once the inspector has slid in.
        DispatchQueue.main.async { nsView.keepInspectorBelowToolbar() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { nsView.keepInspectorBelowToolbar() }
    }

    final class Watcher: NSView {
        private var observer: NSObjectProtocol?
        var isActive = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard window != nil else { return }
            observer = NotificationCenter.default.addObserver(forName: NSSplitView.didResizeSubviewsNotification,
                                                              object: nil, queue: .main) { [weak self] note in
                let splitWindow = (note.object as? NSView)?.window.map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, splitWindow == ObjectIdentifier(window) else { return }
                    self.keepInspectorBelowToolbar()
                }
            }
            DispatchQueue.main.async { [weak self] in self?.keepInspectorBelowToolbar() }
        }

        func keepInspectorBelowToolbar() {
            guard isActive, let content = window?.contentView else { return }
            for item in Self.splitViews(in: content).compactMap({ $0.delegate as? NSSplitViewController }).flatMap(\.splitViewItems)
            // Only while shown: set on a collapsed item, AppKit lays it out full height when it opens.
            where item.behavior == .inspector && !item.isCollapsed && item.allowsFullHeightLayout {
                item.allowsFullHeightLayout = false
            }
        }

        private static func splitViews(in view: NSView) -> [NSSplitView] {
            ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap { splitViews(in: $0) }
        }
    }
}
