import ProofKit
import ProofUI
import SwiftUI
import UIKit

/// The Masks tool on the photo, for a finger or Apple Pencil. Every mask shows a pin: tap one to
/// select its mask, and drag a gradient's or brush mask's pin to move it. The selected linear
/// gradient's middle line turns it and its outer lines change the fade; the selected radial
/// gradient moves from inside its ellipse, sizes from the handles on its sides and turns from the
/// one above it. On a selected brush mask, a finger or the Pencil paints, or erases with Erase
/// chosen, without pressure. While a color range's eyedropper is on, a touch shows a loupe above
/// the finger, and lifting picks the color under it. Two fingers pinch to zoom and drag to pan,
/// since one finger paints.
/// A hovering Pencil, or the pointer, shows the brush's size. On iPhone, tapping a pin offers Delete
/// beside it, as Spot Removal does for a spot (#288). A temporary tool, so it may sit on the photo.
struct MaskOverlay: View {
    let library: Library
    let renderer: RAWRenderer
    let zoom: CanvasZoom
    /// The crop the canvas shows.
    let crop: Crop?
    /// The photo as the camera oriented it, in pixels: the space masks are placed in.
    let photoSize: CGSize

    @State private var hover: CGPoint?
    @State private var press = MaskPress()
    /// The finger or Pencil while a color range's eyedropper is on, in points from the top left.
    @State private var picking: CGPoint?
    /// The mask Delete is offered beside, after a tap on its pin, on iPhone.
    @State private var removalOffer: MaskID?

    /// The ring that marks the point picked around the finger, in points.
    private static let ringRadius = 14.0

    var body: some View {
        GeometryReader { geometry in
            let layout = MaskLayout(size: geometry.size, zoom: zoom, crop: crop, photoSize: photoSize)
            let layers = library.layers
            let paints = MaskPress.paints(library)
            let picks = library.isPickingMaskColor
            let hovered = hover.flatMap { layout.part(at: $0, library: library) }
            // Points from the drawable's pixels, which the zoom works in, to the tool's points.
            let pixelsPerPoint = zoom.viewSize.width / max(geometry.size.width, 1)
            ToolTouches { touch in
                switch touch {
                case let .moved(start, location):
                    if hypot(location.x - start.x, location.y - start.y) >= 4 { removalOffer = nil }
                    if picks {
                        picking = location
                    } else {
                        press.moved(from: start, to: location, layout: layout, library: library)
                    }
                case let .ended(start, location):
                    if picks {
                        picking = nil
                        pickColor(at: location, layout: layout)
                    } else {
                        // A press on a pin, which lifted without moving it.
                        var tappedPin: MaskID?
                        if case let .pin(id)? = press.movingPart,
                           hypot(location.x - start.x, location.y - start.y) < 4 { tappedPin = id }
                        press.ended(at: location, layout: layout, library: library)
                        removalOffer = UIDevice.current.userInterfaceIdiom == .phone ? tappedPin : nil
                    }
                case let .hover(location):
                    hover = location
                    if picks { picking = location }
                case let .zoom(factor, center):
                    picking = nil
                    removalOffer = nil
                    zoom.zoom(by: factor, keeping: CGPoint(x: center.x * pixelsPerPoint, y: center.y * pixelsPerPoint))
                case let .pan(delta):
                    removalOffer = nil
                    zoom.pan(by: CGVector(dx: delta.dx * pixelsPerPoint, dy: delta.dy * pixelsPerPoint))
                case .cancelled:
                    break  // Only Spot Removal lets a second finger take a drag back.
                case .zoomEnded:
                    zoom.settle()
                }
            }
            .overlay {
                MaskMarks(library: library, layout: layout, brush: paints && hovered == nil && !press.isActive ? hover : nil)
                    .allowsHitTesting(false)
            }
            .overlay {
                if picks, let picking, layout.photo.contains(picking) {
                    // The point picked, which the finger covers, marked around its edge, and a
                    // loupe above the finger of the pixels under it.
                    Circle()
                        .strokeBorder(.white, lineWidth: 1.5)
                        .shadow(color: .black.opacity(0.6), radius: 1.5)
                        .frame(width: Self.ringRadius * 2, height: Self.ringRadius * 2)
                        .position(picking)
                        .allowsHitTesting(false)
                    if let pixels = WhiteBalanceSampler(library: library, renderer: renderer, size: geometry.size).pixels(at: picking) {
                        LoupeView(pixels: pixels, isMeasuring: false)
                            .fixedSize()
                            .position(LoupePlacement.touch.center(showing: picking, loupe: LoupeView.size, in: geometry.size))
                            .allowsHitTesting(false)
                    }
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Photo")
            .accessibilityValue(layers.count == 1 ? "1 mask" : "\(layers.count) masks")
            .accessibilityHint(picks ? "Tap a color to add it to the mask"
                : (paints ? "Drag to paint the mask" : "Drag a mask's pin to move it"))
            .accessibilityActions {
                if let id = library.selectedMaskID, layout.pinPoint(of: layers[id.layer].masks[id.mask]) != nil {
                    Button("Delete Mask") { library.removeMask(id) }
                }
            }
            // After the photo's accessibility element, so Delete is a button of its own.
            .overlay {
                if let id = removalOffer, id == library.selectedMaskID,
                   let pin = layout.pinPoint(of: layers[id.layer].masks[id.mask]) {
                    let reach = MaskReach.touch.pin
                    PhotoDeleteButton {
                        library.removeMask(id)
                        removalOffer = nil
                    }
                    // Below the pin, clear of a radial gradient's handles above it.
                    .position(PhotoDeleteButton.position(
                        beside: CGRect(x: pin.x - reach, y: pin.y - reach, width: reach * 2, height: reach * 2),
                        prefersBelow: true, in: geometry.size))
                }
            }
            .onChange(of: picks) { if !picks { picking = nil } }
            // Undo and Redo can put another mask in this one's place.
            .onChange(of: layers.count) { removalOffer = nil }
        }
    }

    private func pickColor(at location: CGPoint, layout: MaskLayout) {
        guard layout.photo.contains(location), let point = layout.point(at: location) else { return }
        let library = library, renderer = renderer
        Task { await library.pickMaskColor(at: point, with: renderer) }
    }
}
