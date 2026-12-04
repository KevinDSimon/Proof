import AppKit
import SwiftUI

/// Keeps the inspector below the toolbar rather than beside the photo's column under it, so the
/// toolbar is one bar with one dividing line across the window (#431). Running up under the
/// toolbar, the inspector gave its part of the bar its own gray and no line, and its divider
/// cut through the bar. SwiftUI's `.inspector` has no setting for this, so it is set on the
/// split view item AppKit makes for it, each time a split view in the window lays out again,
/// since the item is made anew when the inspector's content changes.
struct InspectorBelowToolbar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Watcher() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Watcher: NSView {
        private var observer: NSObjectProtocol?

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

        private func keepInspectorBelowToolbar() {
            guard let content = window?.contentView else { return }
            for item in Self.splitViews(in: content).compactMap({ $0.delegate as? NSSplitViewController }).flatMap(\.splitViewItems)
            where item.behavior == .inspector && item.allowsFullHeightLayout {
                item.allowsFullHeightLayout = false
            }
        }

        private static func splitViews(in view: NSView) -> [NSSplitView] {
            ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap { splitViews(in: $0) }
        }
    }
}
