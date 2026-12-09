import ProofKit
import ProofUI
import SwiftUI
import UIKit

/// The Spot Removal tool on the photo, for a finger or Apple Pencil: a tap covers the spot under
/// it, filled from a nearby area Proof chooses, and a drag paints a stroke over a longer mark,
/// such as a hair. A press on a spot, or on the selected spot's source, selects it and drags it.
/// Two fingers pinch to zoom and drag to pan, since one finger paints; a second finger landing
/// after the first has started a stroke or moved a spot takes that back, so zooming never leaves
/// a stray stroke. A hovering Pencil, or the
/// pointer, shows the next spot's size. On iPhone, tapping a spot offers Delete beside it, as the
/// Curve does for a point. A temporary tool, so it may sit on the photo.
struct SpotOverlay: View {
    let library: Library
    let renderer: RAWRenderer
    let zoom: CanvasZoom
    /// The crop the canvas shows.
    let crop: Crop?
    /// The photo as the camera oriented it, in pixels: the space spots are placed in.
    let photoSize: CGSize

    @State private var hover: CGPoint?
    @State private var press = SpotPress()
    /// The spot Delete is offered beside, after a tap on it, on iPhone.
    @State private var removalOffer: Int?

    var body: some View {
        GeometryReader { geometry in
            let layout = SpotLayout(size: geometry.size, zoom: zoom, crop: crop, photoSize: photoSize)
            let spots = library.selectedEdit?.recipe.spots ?? []
            let selected = library.selectedSpot.flatMap { spots.indices.contains($0) ? $0 : nil }
            let hovered = hover.flatMap { layout.part(at: $0, spots: spots, selected: selected) }
            // Points from the drawable's pixels, which the zoom works in, to the tool's points.
            let pixelsPerPoint = zoom.viewSize.width / max(geometry.size.width, 1)
            ToolTouches(secondFingerZooms: true) { touch in
                switch touch {
                case let .moved(start, location):
                    removalOffer = nil
                    press.moved(from: start, to: location, layout: layout, library: library)
                case let .ended(start, location):
                    let distance = hypot(location.x - start.x, location.y - start.y)
                    // A press already on a spot or source, which lifted without moving it.
                    let tappedExisting = press.isActive && press.painted == nil && distance < 4
                    press.ended(at: location, distance: distance, layout: layout, library: library, renderer: renderer)
                    if tappedExisting && UIDevice.current.userInterfaceIdiom == .phone {
                        removalOffer = library.selectedSpot
                    }
                case .cancelled:
                    press.cancel(library: library)
                case let .hover(location):
                    hover = location
                case let .zoom(factor, center):
                    removalOffer = nil
                    zoom.zoom(by: factor, keeping: CGPoint(x: center.x * pixelsPerPoint, y: center.y * pixelsPerPoint))
                case let .pan(delta):
                    removalOffer = nil
                    zoom.pan(by: CGVector(dx: delta.dx * pixelsPerPoint, dy: delta.dy * pixelsPerPoint))
                case .zoomEnded:
                    zoom.settle()
                }
            }
            .overlay {
                SpotMarks(library: library, layout: layout, brush: hovered == nil && !press.isActive ? hover : nil,
                          hovered: hovered, isPainting: press.painted != nil)
                    .allowsHitTesting(false)
            }
            .accessibilityElement()
            .accessibilityLabel("Photo")
            .accessibilityValue(spots.count == 1 ? "1 spot" : "\(spots.count) spots")
            .accessibilityHint("Tap a blemish to remove it, or drag over a longer one, such as a hair")
            .accessibilityActions {
                if let selected {
                    Button("Delete Spot") { library.removeSpot(at: selected) }
                }
            }
            // After the photo's accessibility element, so Delete is a button of its own.
            .overlay {
                if let index = removalOffer, index == selected {
                    let spot = spots[index]
                    PhotoDeleteButton {
                        library.removeSpot(at: index)
                        removalOffer = nil
                    }
                    // Away from the source, so it can still be dragged.
                    .position(PhotoDeleteButton.position(
                        beside: layout.bounds(of: spot),
                        prefersBelow: layout.shown(spot.source).y < layout.shown(spot.center).y,
                        in: geometry.size))
                }
            }
            // Undo and Redo can put another spot in this one's place.
            .onChange(of: spots.count) { removalOffer = nil }
        }
    }
}
