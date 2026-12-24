import ProofKit
import SwiftUI

/// The tone curve: a channel picker, a square graph of the chosen channel's curve with the
/// photo's histogram behind it, and for an edit that already sets them, black, midtone and white
/// handles under the graph (#445).
///
/// Clicking or tapping the graph adds a point on the curve and dragging it moves it. With a
/// pointer, a drag that starts on the curve adds a point and moves it in one go. On touch only a
/// drag that starts on a point is the editor's; every other drag scrolls the panel (#504).
/// A point is removed by dragging it off the graph, by double-clicking or double-tapping it, or by selecting
/// it and pressing Delete. On touch, tapping a point also offers a Delete button beside it, since
/// a double-tap and a drag off the graph can't be seen. The end points can't be removed. Arrow keys nudge the selected point,
/// Shift for larger steps.
/// The handles apply before the points: the graph draws the whole channel, handles and points
/// together, and each point where it lands on that curve.
///
/// The red, green and blue curves are drawn in the histogram's colors, so like the histogram
/// they are an exception to the inspector's gray.
///
/// With a film chosen, a thin gray line behind the curve shows the film's own response, from
/// −6 to +6 EV at the photo's Exposure (`FilmResponse`, #400). It is only a reference: the
/// editable curve works on top of the film.
public struct CurveEditor: View {
    let library: Library
    /// For the iPhone's Light sheet (#380): a regular-size channel picker for a finger, larger
    /// points, no black, midtone and white handles, and a graph short enough to show whole at the
    /// sheet's medium height.
    let isPhoneSheet: Bool
    /// Where the chosen channel is kept, for a panel that shows the curve only some of the time.
    private let keptChannel: Binding<ToneCurve.Channel>?
    @State private var ownChannel: ToneCurve.Channel = .rgb
    @State private var selected: Int?
    /// The point a tap offered to remove, on touch.
    @State private var removalOffer: Int?
    @State private var drag: Drag?
    @State private var doublePress = DoublePress<Int>(interval: DoubleClickCheck.touch.interval)
    /// The graph's size, which the gesture needs to turn locations into curve values.
    @State private var canvasSize: CGSize = .zero
    /// Stops watching the keyboard, and clicks elsewhere, while a point is selected.
    @State private var stopWatchingKeys: (@MainActor () -> Void)?
    /// The graph's frame in the window, to tell a click on it from a click elsewhere.
    @State private var graphFrame: CGRect = .zero
    /// The film's response for `filmLineKey`, worked out off the main thread: the first time a
    /// stock is drawn its tables may not have been read yet.
    @State private var filmLine: [SIMD2<Double>] = []
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.doubleClickCheck) private var doubleClickCheck
    @Environment(\.editKeyWatch) private var editKeyWatch
    @Environment(\.showsRemovalPointer) private var showsRemovalPointer
    /// True while a drag is in progress. It resets when the drag ends and also when the system
    /// cancels it, which `onEnded` doesn't report, so a drag can't be left half finished.
    @GestureState private var isDragging = false

    /// A drag in progress: the point being moved, the channel's points when it started, where on
    /// the point it was grabbed, so the point doesn't jump to the pointer, and whether the point
    /// is off the graph and will be removed. A press away from every point moves nothing until
    /// it is known to be a drag that started on the curve (#493).
    private struct Drag {
        var index: Int?
        var points: [CurvePoint]
        var offset: CGSize
        var added: Bool
        var startsOnCurve = false
        var moved = false
        var isRemoving = false
    }

    /// How close a click must be to a point to grab it, and how far past the plot's edge a point
    /// must be dragged to be removed. A fingertip covers far more than a pointer, so touch reaches
    /// further, close to the 44-point target Apple asks for.
    #if os(macOS)
    private static let hitRadius: CGFloat = 8
    #else
    private static let hitRadius: CGFloat = 20
    #endif
    private static let removeDistance: CGFloat = 12

    public init(library: Library, isPhoneSheet: Bool = false, channel: Binding<ToneCurve.Channel>? = nil) {
        self.library = library
        self.isPhoneSheet = isPhoneSheet
        keptChannel = channel
    }

    private var channel: ToneCurve.Channel { keptChannel?.wrappedValue ?? ownChannel }

    public var body: some View {
        // More room under the channels on the iPhone, where the regular-size picker sits close
        // to the top of the graph otherwise.
        VStack(alignment: .leading, spacing: isPhoneSheet ? 18 : 6) {
            Picker("Channel", selection: keptChannel ?? $ownChannel) {
                ForEach(ToneCurve.Channel.allCases, id: \.self) { Text(Self.title(of: $0)) }
            }
            .segmentedPicker()
            .labelsHidden()
            // Small, with flexible segments so it spans the row like the slider tracks. The
            // segmented control sizes every segment to its longest label once it redraws; at the
            // regular size the four together are wider than the default inspector, which pushed
            // the section sideways. At the small size they fit, so flexible sizing only ever
            // widens them. Its width must not be set from the graph's: the two would feed each
            // other.
            // The iPhone sheet's width fits the regular size, which is easier to tap.
            .controlSize(isPhoneSheet ? .regular : .small)
            .buttonSizing(.flexible)
            .frame(maxWidth: .infinity)
            // The other rows' text sits a little below the card's edge; match it.
            .padding(.top, 2)
            .onChange(of: channel) { selected = nil; removalOffer = nil }

            VStack(spacing: 2) {
                graphGestures(Canvas { context, size in draw(in: &context, size: size) }
                    // A fixed height rather than a square: a height that follows the width can
                    // feed back into the inspector's layout and make the section jump.
                    .frame(maxWidth: .infinity)
                    .frame(height: isPhoneSheet ? Self.phoneGraphHeight : Self.graphHeight)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { canvasSize = $0 }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { graphFrame = $0 }
                    .contentShape(Rectangle()))
                    .onChange(of: isDragging) { if !isDragging { endDrag() } }
                    .onChange(of: selected) { updateKeyWatch() }
                    .task(id: filmLineKey) {
                        let key = filmLineKey
                        filmLine = await Task.detached(priority: .userInitiated) {
                            FilmResponse.points(for: key.film, exposure: key.exposure)
                        }.value
                    }
                    .onDisappear { selected = nil; updateKeyWatch() }
                    .accessibilityElement()
                    .accessibilityLabel("Tone curve")
                    .accessibilityValue("\(Self.title(of: channel)), \(points.count) points")
                    .accessibilityHint(Self.hint)
                    // Over the graph, not the photo: a small, temporary control for one point.
                    .overlay { removeButton }
                    .onChange(of: points) { removalOffer = nil }
                // The handles belong to the RGB curve, as in Lightroom. They show only for an edit
                // that already sets them (#445): points do the same job, and handles set before
                // still render and reset with the curve. The iPhone leaves them out (#380).
                if !isPhoneSheet, channel == .rgb, library.selectedEdit?.recipe.offersLevels == true {
                    LevelsTrack(library: library, channel: .rgb, color: Self.color(of: .rgb))
                }
            }
            // The plot's edges line up with the other rows' content, like the slider tracks;
            // the margin that keeps corner points and end handles whole hangs into the row's
            // own padding instead of narrowing the plot.
            .padding(.horizontal, -Self.inset)
            .padding(.bottom, 2)
        }
        // Takes the inspector's width rather than asking for one. The inspector grows to fit
        // its content's preferred width, and the picker's preferred width is a little wider than
        // the default inspector, so without this the panel widened whenever the curve redrew.
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
    }

    private var curve: ToneCurve { library.selectedEdit?.recipe.curve ?? ToneCurve() }
    private var points: [CurvePoint] { curve[channel] }
    private var levels: LevelsMap { LevelsMap(curve[levels: channel]) }

    /// The film and Exposure the photo renders with: none while the Film card is switched off.
    private struct FilmLineKey: Equatable, Sendable {
        var film: Film?
        var exposure: Double
    }

    private var filmLineKey: FilmLineKey {
        let recipe = library.selectedEdit?.recipe.rendered
        return FilmLineKey(film: recipe?.film, exposure: recipe?.basic.exposure ?? 0)
    }

    // MARK: Drawing

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        context.translateBy(x: Self.inset, y: Self.inset)
        let size = Self.plotSize(size)
        let faint = Color.primary.opacity(0.1)
        if let field = Self.colorField(of: channel) {
            // What the color channel does where: raising the curve adds the channel's color,
            // lowering it adds the opposite one, as Lightroom shades it.
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [field.color.opacity(0.32), field.color.opacity(0.06),
                                                                 field.opposite.opacity(0.06), field.opposite.opacity(0.32)]),
                                               startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
        }
        if let histogram = library.selectedHistogram {
            let bins: [Float] = switch channel {
            case .rgb: (0..<Histogram.binCount).map { (histogram.red[$0] + histogram.green[$0] + histogram.blue[$0]) / 3 }
            case .red: histogram.red
            case .green: histogram.green
            case .blue: histogram.blue
            }
            context.fill(HistogramView.area(of: bins, peak: HistogramView.peak(of: histogram), in: size),
                         with: .color(Color.primary.opacity(0.1)))
        }
        var grid = Path()
        for i in 1..<4 {
            let x = size.width * CGFloat(i) / 4, y = size.height * CGFloat(i) / 4
            grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
            grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(grid, with: .color(faint), lineWidth: 0.5)
        context.stroke(Path(CGRect(origin: .zero, size: size)), with: .color(faint), lineWidth: 1)
        context.stroke(Path { $0.move(to: CGPoint(x: 0, y: size.height)); $0.addLine(to: CGPoint(x: size.width, y: 0)) },
                       with: .color(faint), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
        // The film's response, behind every curve, in gray on every channel: it is what a
        // neutral tone brings to the curve, whichever channel is shown.
        if filmLineKey.film != nil, filmLine.count > 1 {
            context.stroke(Path { path in
                for (i, point) in filmLine.enumerated() {
                    let location = CGPoint(x: point.x * size.width, y: (1 - point.y) * size.height)
                    if i == 0 { path.move(to: location) } else { path.addLine(to: location) }
                }
            }, with: .color(Color.primary.opacity(0.3)), lineWidth: 1)
        }

        // The other channels' curves, faintly, where they aren't straight.
        for other in ToneCurve.Channel.allCases where other != channel && !curve.isIdentity(other) {
            context.stroke(path(of: curve.function(of: other), in: size),
                           with: .color(Self.color(of: other).opacity(0.35)), lineWidth: 1)
        }
        let color = Self.color(of: channel)
        let removing = drag?.isRemoving == true
        context.stroke(path(of: curve.function(of: channel), in: size), with: .color(color), lineWidth: 1.5)
        // Larger on the iPhone, where a finger has to find them; the ring still fits the inset.
        let dotRadius: CGFloat = isPhoneSheet ? 6 : 4.5, ringRadius: CGFloat = isPhoneSheet ? 9 : 7.5
        for (index, point) in points.enumerated() {
            let center = position(of: point, in: size)
            // As in Lightroom: a light gray dot outlined in the curve's color.
            let dot = Path(ellipseIn: CGRect(x: center.x - dotRadius, y: center.y - dotRadius,
                                             width: 2 * dotRadius, height: 2 * dotRadius))
            context.fill(dot, with: .color(Color(white: colorScheme == .dark ? 0.62 : 0.82)))
            context.stroke(dot, with: .color(color), lineWidth: 1.5)
            if index == selected, !removing {
                context.stroke(Path(ellipseIn: CGRect(x: center.x - ringRadius, y: center.y - ringRadius,
                                                      width: 2 * ringRadius, height: 2 * ringRadius)),
                               with: .color(color), lineWidth: 1.5)
            }
        }
    }

    private func path(of function: (Double) -> Double, in size: CGSize) -> Path {
        Path { path in
            let steps = 256
            for i in 0...steps {
                let x = Double(i) / Double(steps)
                let point = CGPoint(x: x * size.width, y: (1 - function(x)) * size.height)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }

    /// Room around the plot so a point at a corner, and its selection ring, isn't cut off.
    static let inset: CGFloat = 9
    static let graphHeight: CGFloat = 220
    /// On an iPhone 18 Pro, the graph fits under the pickers at the sheet's medium height.
    static let phoneGraphHeight: CGFloat = 220

    private static func plotSize(_ size: CGSize) -> CGSize {
        CGSize(width: max(size.width - 2 * inset, 0), height: max(size.height - 2 * inset, 0))
    }

    private static func inPlot(_ location: CGPoint) -> CGPoint {
        CGPoint(x: location.x - inset, y: location.y - inset)
    }

    /// Where a point sits on the graph: its input goes through the handles first, so it is drawn
    /// where the handles move it.
    private func position(of point: CurvePoint, in size: CGSize) -> CGPoint {
        CGPoint(x: levels.inverse(point.input) * size.width, y: (1 - point.output) * size.height)
    }

    /// The point a location on the graph stands for, before clamping.
    private func value(at location: CGPoint, in size: CGSize) -> CurvePoint {
        CurvePoint(levels(location.x / size.width), 1 - location.y / size.height)
    }

    // MARK: Editing

    /// The graph with the pointer's drag, or on touch a tap and a drag that only takes points.
    /// SwiftUI's own drag would keep the panel from scrolling (#504).
    @ViewBuilder private func graphGestures(_ graph: some View) -> some View {
        if let curvePointDrag = library.curvePointDrag {
            curvePointDrag(AnyView(graph.onTapGesture { tap(at: $0) }), pointDragActions)
        } else {
            graph.gesture(dragGesture)
        }
    }

    private var pointDragActions: CurvePointDragActions {
        CurvePointDragActions(startsOnPoint: { start in
            point(at: Self.inPlot(start), in: Self.plotSize(canvasSize)) != nil
        }, changed: { start, location in
            let size = Self.plotSize(canvasSize)
            guard size.width > 0 else { return }
            if drag == nil { drag = startDrag(at: Self.inPlot(start), in: size) }
            guard var current = drag, current.index != nil else { return }
            current.moved = true
            move(current, to: Self.inPlot(location), in: size)
        }, ended: {
            endDrag()
        })
    }

    /// A tap on a point offers to remove it, or removes it on the second; elsewhere it adds one.
    private func tap(at location: CGPoint) {
        let size = Self.plotSize(canvasSize)
        guard size.width > 0 else { return }
        let location = Self.inPlot(location)
        removalOffer = nil
        guard let index = point(at: location, in: size) else { return addPoint(at: location, in: size) }
        selected = index
        press(index)
    }

    /// The point close enough to `location` to take, if any.
    private func point(at location: CGPoint, in size: CGSize) -> Int? {
        let points = points
        let nearest = points.indices.min { distance(points[$0], location, size) < distance(points[$1], location, size) }
        return nearest.flatMap { distance(points[$0], location, size) <= Self.hitRadius ? $0 : nil }
    }

    private func addPoint(at location: CGPoint, in size: CGSize) {
        selected = nil
        guard let (added, index) = CurveEditing.adding(at: value(at: location, in: size).input, to: points) else { return }
        set(added)
        selected = index
        doublePress.cancel()
    }

    /// A second click or tap on the same point, without moving it, removes it.
    private func press(_ index: Int) {
        doublePress.interval = doubleClickCheck.interval
        if doublePress.press(index) {
            selected = index
            removeSelected()
        } else {
            #if !os(macOS)
            // The Mac has double-click and the Delete key; a pointer doesn't cover the point.
            if CurveEditing.canRemove(at: index, in: points) { removalOffer = index }
            #endif
        }
    }

    /// Moves the dragged point to `location`, or takes it away while that is off the graph.
    private func move(_ current: Drag, to location: CGPoint, in size: CGSize) {
        guard let index = current.index else { return }
        var current = current
        let target = CGPoint(x: location.x + current.offset.width, y: location.y + current.offset.height)
        let isEnd = index == 0 || index == current.points.count - 1
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -Self.removeDistance, dy: -Self.removeDistance)
        let removing = !isEnd && !bounds.contains(target)
        if removing != current.isRemoving {
            // The Mac's "poof" pointer says the point will go when the button is released.
            showsRemovalPointer(removing)
            current.isRemoving = removing
        }
        drag = current
        set(moving(index, of: current.points, to: target, removing: removing, in: size))
    }

    /// One drag is one undo step.
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                let size = Self.plotSize(canvasSize)
                guard size.width > 0 else { return }
                if drag == nil {
                    drag = startDrag(at: Self.inPlot(value.startLocation), in: size)
                }
                guard var current = drag else { return }
                let isMoving = hypot(value.translation.width, value.translation.height) > Self.moveDistance
                // A point is added only once a drag that started on the curve moves; a drag
                // elsewhere leaves the curve alone (#493).
                if current.index == nil, CurveEditing.pressAddsPoint(startsOnCurve: current.startsOnCurve, moved: isMoving, ended: false) {
                    if let adding = addingDrag(at: Self.inPlot(value.startLocation), to: current.points, in: size) {
                        current = adding
                        selected = adding.index
                        library.isAdjusting = true
                    }
                }
                guard current.index != nil else { drag = current; return }
                if isMoving { current.moved = true }
                move(current, to: Self.inPlot(value.location), in: size)
            }
            // Only a press that ends where it started adds a point away from the curve.
            .onEnded { value in
                let size = Self.plotSize(canvasSize)
                let moved = hypot(value.translation.width, value.translation.height) > Self.moveDistance
                // A drag from the curve added its point as it moved.
                guard size.width > 0, CurveEditing.pressAddsPoint(startsOnCurve: false, moved: moved, ended: true) else { return }
                let location = Self.inPlot(value.startLocation)
                guard point(at: location, in: size) == nil else { return }
                addPoint(at: location, in: size)
            }
    }

    /// How far a press must move to be a drag rather than a click or tap.
    private static let moveDistance: CGFloat = 2

    @ViewBuilder private var removeButton: some View {
        if let index = removalOffer, points.indices.contains(index) {
            let center = position(of: points[index], in: Self.plotSize(canvasSize))
            let x = center.x + Self.inset, y = center.y + Self.inset
            Button("Delete") {
                selected = index
                removeSelected()
                removalOffer = nil
            }
            .buttonStyle(.plain)
            .font(.subheadline)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color(white: 0.3), in: .capsule)
            .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
            .fixedSize()
            // Above the point, clear of the finger, or below it near the top of the graph; kept
            // inside the graph at the sides.
            .position(x: min(max(x, 48), max(canvasSize.width - 48, 48)), y: y < 44 ? y + 34 : y - 34)
            .transition(.opacity)
        }
    }

    private func endDrag() {
        guard let ended = drag else { return }
        if ended.isRemoving { showsRemovalPointer(false) }
        drag = nil
        if let index = ended.index, !ended.moved, !ended.added {
            press(index)
        } else {
            doublePress.cancel()
        }
        library.isAdjusting = false
    }

    private func startDrag(at location: CGPoint, in size: CGSize) -> Drag {
        removalOffer = nil
        let current = points
        if let nearest = point(at: location, in: size) {
            library.isAdjusting = true
            let center = position(of: current[nearest], in: size)
            selected = nearest
            return Drag(index: nearest, points: current,
                        offset: CGSize(width: center.x - location.x, height: center.y - location.y), added: false)
        }
        // Whether the press is on the curve is settled now, against the curve as it was pressed.
        var onCurve = false
        if let adding = addingDrag(at: location, to: current, in: size), let index = adding.index {
            onCurve = distance(adding.points[index], location, size) <= Self.hitRadius
        }
        return Drag(index: nil, points: current, offset: .zero, added: false, startsOnCurve: onCurve)
    }

    /// A drag of a new point on the curve at `location`'s input, so the curve doesn't change
    /// until the point is moved; nil where no point can be added.
    private func addingDrag(at location: CGPoint, to points: [CurvePoint], in size: CGSize) -> Drag? {
        guard let (added, index) = CurveEditing.adding(at: value(at: location, in: size).input, to: points) else { return nil }
        let center = position(of: added[index], in: size)
        return Drag(index: index, points: added,
                    offset: CGSize(width: center.x - location.x, height: center.y - location.y), added: true)
    }

    /// `points` with the point at `index` moved to `target`, kept between its neighbors and
    /// inside the graph, or without it while it is dragged off the graph.
    private func moving(_ index: Int, of points: [CurvePoint], to target: CGPoint, removing: Bool,
                        in size: CGSize) -> [CurvePoint] {
        var points = points
        if removing {
            points.remove(at: index)
            selected = nil
            return points
        }
        points[index] = CurveEditing.clamped(value(at: target, in: size), at: index, in: points)
        selected = index
        return points
    }

    // MARK: Keyboard

    /// While a point is selected, Delete removes it and the arrow keys nudge it, Shift for larger
    /// steps, and a click anywhere else deselects it, so the keys go back to the other controls.
    private func updateKeyWatch() {
        if selected == nil, let stop = stopWatchingKeys {
            stop()
            stopWatchingKeys = nil
        } else if selected != nil, stopWatchingKeys == nil {
            stopWatchingKeys = editKeyWatch.start({ graphFrame }, { selected = nil }) { key, shift in
                let step = shift ? 0.1 : 0.01
                return switch key {
                case .delete: removeSelected()
                case .left: nudge(dx: -step, dy: 0)
                case .right: nudge(dx: step, dy: 0)
                case .down: nudge(dx: 0, dy: -step)
                case .up: nudge(dx: 0, dy: step)
                }
            }
        }
    }

    private func nudge(dx: Double, dy: Double) -> Bool {
        guard let selected, points.indices.contains(selected) else { return false }
        var point = points[selected]
        point.input += dx
        point.output += dy
        var moved = points
        moved[selected] = CurveEditing.clamped(point, at: selected, in: points)
        set(moved)
        return true
    }

    @discardableResult
    private func removeSelected() -> Bool {
        guard let selected, CurveEditing.canRemove(at: selected, in: points) else { return false }
        var removed = points
        removed.remove(at: selected)
        self.selected = nil
        set(removed)
        return true
    }

    private func set(_ points: [CurvePoint]) {
        let channel = channel
        library.switchOn(.curve)
        library.changeEdit { $0.curve[channel] = points }
    }

    private func distance(_ point: CurvePoint, _ location: CGPoint, _ size: CGSize) -> CGFloat {
        let center = position(of: point, in: size)
        return hypot(center.x - location.x, center.y - location.y)
    }

    #if os(macOS)
    private static let hint = "Click to add a point, or drag the curve to add one and move it. Drag a point off the graph or double-click it to remove it."
    #else
    private static let hint = "Tap to add a point, and drag a point to move it. Tap a point for Delete, or drag it off the graph or double-tap it to remove it."
    #endif

    static func title(of channel: ToneCurve.Channel) -> String {
        switch channel {
        case .rgb: "RGB"
        case .red: "Red"
        case .green: "Green"
        case .blue: "Blue"
        }
    }

    /// A color channel's own color and its opposite: cyan for red, magenta for green, yellow
    /// for blue.
    private static func colorField(of channel: ToneCurve.Channel) -> (color: Color, opposite: Color)? {
        switch channel {
        case .rgb: nil
        case .red: (HistogramView.red, Color(red: 0.25, green: 0.85, blue: 0.9))
        case .green: (HistogramView.green, Color(red: 0.9, green: 0.35, blue: 0.85))
        case .blue: (HistogramView.blue, Color(red: 0.95, green: 0.85, blue: 0.3))
        }
    }

    static func color(of channel: ToneCurve.Channel) -> Color {
        switch channel {
        case .rgb: .primary
        case .red: HistogramView.red
        case .green: HistogramView.green
        case .blue: HistogramView.blue
        }
    }
}

/// The black, midtone and white handles under the curve, as in Photoshop's Levels: drag the
/// black or white handle inward to clip, and the midtone handle to brighten (left) or darken
/// (right) the middle tones. The midtone keeps its place between the other two as they move.
/// Double-clicking or double-tapping a handle puts it back.
private struct LevelsTrack: View {
    let library: Library
    let channel: ToneCurve.Channel
    let color: Color
    @State private var dragged: Handle?
    @State private var doublePress = DoublePress<Handle>(interval: DoubleClickCheck.touch.interval)
    @Environment(\.doubleClickCheck) private var doubleClickCheck
    @State private var moved = false
    @State private var width: CGFloat = 0
    @GestureState private var isDragging = false

    private enum Handle: CaseIterable { case black, midtone, white }

    static let height: CGFloat = 16
    #if os(macOS)
    private static let hitDistance: CGFloat = 12
    #else
    private static let hitDistance: CGFloat = 20
    #endif

    var body: some View {
        Canvas { context, size in draw(in: &context, size: size) }
            .frame(height: Self.height)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($isDragging) { _, isDragging, _ in isDragging = true }
                .onChanged(changed))
            .onChange(of: isDragging) { if !isDragging { ended() } }
            .accessibilityRepresentation {
                VStack {
                    Slider(value: binding(\.black, range: 0...1), in: 0...1) { Text("\(CurveEditor.title(of: channel)) black point") }
                    Slider(value: binding(\.midtone, range: LevelsMap.midtoneRange), in: LevelsMap.midtoneRange) {
                        Text("\(CurveEditor.title(of: channel)) midtone")
                    }
                    Slider(value: binding(\.white, range: 0...1), in: 0...1) { Text("\(CurveEditor.title(of: channel)) white point") }
                }
            }
    }

    private var levels: LevelsMap { LevelsMap(library.selectedEdit?.recipe.curve[levels: channel] ?? Levels()) }

    private func x(of handle: Handle, map: LevelsMap) -> Double {
        switch handle {
        case .black: map.black
        case .white: map.white
        case .midtone: map.black + map.midtone * (map.white - map.black)
        }
    }

    /// The track spans the graph's plot, which is inset from the card by `CurveEditor.inset`; the
    /// handles at the ends hang into that margin rather than being cut off.
    private func plotWidth(_ width: CGFloat) -> CGFloat { max(width - 2 * CurveEditor.inset, 1) }

    /// Drawing passes the canvas's own width; the gesture uses the measured one.
    private func pixel(of handle: Handle, map: LevelsMap, width: CGFloat? = nil) -> CGFloat {
        CurveEditor.inset + x(of: handle, map: map) * plotWidth(width ?? self.width)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let inset = CurveEditor.inset
        let bar = CGRect(x: inset, y: 1, width: max(size.width - 2 * inset, 0), height: 3)
        context.fill(Path(roundedRect: bar, cornerRadius: 1.5),
                     with: .linearGradient(Gradient(colors: [.black, channel == .rgb ? .white : color]),
                                           startPoint: CGPoint(x: bar.minX, y: 0), endPoint: CGPoint(x: bar.maxX, y: 0)))
        let map = levels
        let fills: [Handle: Color] = [.black: Color(white: 0.08), .midtone: Color(white: 0.5), .white: Color(white: 0.96)]
        for handle in Handle.allCases {
            let center = pixel(of: handle, map: map, width: size.width)
            let triangle = Path { p in
                p.move(to: CGPoint(x: center, y: 5))
                p.addLine(to: CGPoint(x: center + 5.5, y: 14))
                p.addLine(to: CGPoint(x: center - 5.5, y: 14))
                p.closeSubpath()
            }
            context.fill(triangle, with: .color(fills[handle]!))
            context.stroke(triangle, with: .color(Color.primary.opacity(dragged == handle ? 0.9 : 0.45)), lineWidth: 1)
        }
    }

    private func changed(_ value: DragGesture.Value) {
        guard width > 0 else { return }
        let map = levels
        if dragged == nil {
            let start = value.startLocation.x
            let hits = Handle.allCases.filter { abs(pixel(of: $0, map: map) - start) <= Self.hitDistance }
            // Where black and white meet, the one on the side of the click, so both can still be
            // pulled apart; otherwise the nearest.
            let nearest: Handle? = if hits.contains(.black), hits.contains(.white) {
                start > (pixel(of: .black, map: map) + pixel(of: .white, map: map)) / 2 ? .white : .black
            } else {
                hits.min { abs(pixel(of: $0, map: map) - start) < abs(pixel(of: $1, map: map) - start) }
            }
            guard let nearest else { return }
            dragged = nearest
            moved = false
            library.isAdjusting = true
        }
        guard let dragged else { return }
        if abs(value.translation.width) > 2 { moved = true }
        let position = min(max((value.location.x - CurveEditor.inset) / plotWidth(width), 0), 1)
        var levels = Levels(black: map.black, midtone: map.midtone, white: map.white)
        switch dragged {
        case .black: levels.black = min(position, map.white - LevelsMap.minimumGap)
        case .white: levels.white = max(position, map.black + LevelsMap.minimumGap)
        case .midtone:
            let relative = (position - map.black) / (map.white - map.black)
            levels.midtone = min(max(relative, LevelsMap.midtoneRange.lowerBound), LevelsMap.midtoneRange.upperBound)
        }
        set(levels)
    }

    private func ended() {
        guard let handle = dragged else { return }
        dragged = nil
        doublePress.interval = doubleClickCheck.interval
        if !moved {
            if doublePress.press(handle) {
                var levels = library.selectedEdit?.recipe.curve[levels: channel] ?? Levels()
                switch handle {
                case .black: levels.black = 0
                case .midtone: levels.midtone = 0.5
                case .white: levels.white = 1
                }
                set(levels)
            }
        } else {
            doublePress.cancel()
        }
        library.isAdjusting = false
    }

    private func set(_ levels: Levels) {
        let channel = channel
        let rounded = Levels(black: CurveEditing.rounded(levels.black), midtone: CurveEditing.rounded(levels.midtone),
                             white: CurveEditing.rounded(levels.white))
        library.switchOn(.curve)
        library.changeEdit { $0.curve[levels: channel] = rounded }
    }

    private func binding(_ keyPath: WritableKeyPath<Levels, Double>, range: ClosedRange<Double>) -> Binding<Double> {
        Binding(get: { library.selectedEdit?.recipe.curve[levels: channel][keyPath: keyPath] ?? Levels()[keyPath: keyPath] },
                set: { value in
                    var levels = library.selectedEdit?.recipe.curve[levels: channel] ?? Levels()
                    levels[keyPath: keyPath] = min(max(value, range.lowerBound), range.upperBound)
                    let map = LevelsMap(levels)
                    set(Levels(black: map.black, midtone: map.midtone, white: map.white))
                })
    }
}
