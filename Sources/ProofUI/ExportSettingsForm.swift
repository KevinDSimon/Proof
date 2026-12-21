import ProofKit
import SwiftUI

/// The export sheet's choices, in both apps: format and quality, size, color space, border and Remove
/// Location. Each app puts these sections in its own `Form`, with its own destinations and
/// buttons around them. The choices are the same on every device, Print and separate margins
/// included (#595); only the border's color is simpler on iPad and iPhone.
public struct ExportSettingsForm: View {
    @Binding var settings: ExportSettings
    /// The first photo's thumbnail, shown inside the border or on the paper.
    let preview: CGImage?

    public init(settings: Binding<ExportSettings>, preview: CGImage? = nil) {
        _settings = settings
        self.preview = preview
    }

    public var body: some View {
        Section {
            Picker("Format", selection: $settings.format) {
                ForEach(ExportSettings.Format.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .segmentedPicker()
            if settings.format.hasQuality {
                LabeledContent("Quality") {
                    HStack {
                        Slider(value: $settings.quality, in: 0.1...1, step: 0.05)
                            .tint(.sliderFill)
                        Text(settings.quality, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            } else {
                Text("16 bits per channel, uncompressed, for printing and further editing.")
                    .foregroundStyle(.secondary)
            }
        }
        Section {
            Picker("Size", selection: $settings.size) {
                ForEach(ExportSettings.Size.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .segmentedPicker()
            if settings.isOnPaper {
                // The paper sets the size; only its resolution is left to choose.
                Picker("Paper", selection: $settings.paper) {
                    ForEach(ExportSettings.Paper.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                resolution
                if let preview, !settings.border.isOn {
                    ExportBorderPreview(image: preview, settings: settings)
                        .frame(maxWidth: .infinity)
                }
                Text(paperSummary(photo: preview.map { CGSize(width: $0.width, height: $0.height) }))
                    .foregroundStyle(.secondary)
            } else if settings.size == .longEdge {
                LabeledContent("Long Edge") {
                    HStack {
                        TextField("Long Edge", value: $settings.longEdge, format: .number.precision(.fractionLength(0...2)))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                            .decimalKeyboard()
                        Picker("Unit", selection: $settings.unit) {
                            ForEach(ExportSettings.Unit.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                if settings.unit.isPrintSize {
                    resolution
                }
                Text(sizeSummary)
                    .foregroundStyle(.secondary)
            }
        }
        Section {
            Picker("Color Space", selection: $settings.colorSpace) {
                ForEach(ExportSettings.ColorSpace.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Text(colorHint)
                .foregroundStyle(.secondary)
        }
        Section {
            Toggle("Border", isOn: $settings.border.isOn)
                .toggleStyle(.switch)
                .tint(.highlight)
            if settings.border.isOn {
                if let preview {
                    ExportBorderPreview(image: preview, settings: settings)
                        .frame(maxWidth: .infinity)
                }
                // The paper has its own shape.
                if !settings.isOnPaper {
                    Picker("Ratio", selection: $settings.border.shape) {
                        ForEach(ExportBorder.Shape.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                margins
                borderColor
                Text(settings.isOnPaper
                     ? "The margins of the paper. The photo is fitted inside them."
                     : "Added around the photo. Size sets the photo, not the border.")
                    .foregroundStyle(.secondary)
            }
        }
        Section {
            Toggle("Remove Location", isOn: $settings.removesLocation)
                .toggleStyle(.switch)
                .tint(.highlight)
        }
    }

    private var resolution: some View {
        LabeledContent("Resolution") {
            HStack {
                TextField("Resolution", value: $settings.resolution, format: .number.precision(.fractionLength(0)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                    .decimalKeyboard()
                Text("ppi")
            }
        }
    }

    // MARK: Margins

    /// Thickness for every side, or each side on its own.
    @ViewBuilder private var margins: some View {
        Toggle("Separate Margins", isOn: $settings.border.separateMargins)
            .toggleStyle(.switch)
            .tint(.highlight)
        if settings.border.separateMargins {
            margin("Top", \.top)
            margin("Bottom", \.bottom)
            margin("Left", \.left)
            margin("Right", \.right)
        } else {
            LabeledContent("Thickness") {
                steps(Binding { Double(settings.border.thickness) } set: { settings.border.thickness = Int($0.rounded()) },
                      in: ExportBorder.thicknessRange)
            }
        }
    }

    /// A length in the export's unit for a print size or paper, Thickness steps for pixels.
    @ViewBuilder private func margin(_ title: String, _ side: WritableKeyPath<ExportBorder.Margins, Double>) -> some View {
        LabeledContent(title) {
            if settings.hasPhysicalMargins {
                let factor = settings.lengthUnit == .centimeters ? 2.54 : 1
                HStack {
                    TextField(title, value: Binding { settings.border.marginInches[keyPath: side] * factor } set: {
                        settings.border.marginInches[keyPath: side] = max($0, 0) / factor
                    }, format: .number.precision(.fractionLength(0...2)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                        .decimalKeyboard()
                    Text(settings.lengthUnit.title)
                }
            } else {
                steps($settings.border.marginSteps[dynamicMember: side], in: ExportBorder.marginStepsRange)
            }
        }
    }

    private func steps(_ value: Binding<Double>, in range: ClosedRange<Int>) -> some View {
        HStack {
            Slider(value: value, in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                .tint(.sliderFill)
            Text(Int(value.wrappedValue.rounded()), format: .number)
                .monospacedDigit()
                .frame(width: 40, alignment: .trailing)
        }
    }

    /// Any color on the Mac. On iPad and iPhone, White or Black, which is what a post needs.
    @ViewBuilder private var borderColor: some View {
        #if os(iOS)
        Picker("Color", selection: $settings.border.color) {
            Text("White").tag(ExportBorder.Color.white)
            Text("Black").tag(ExportBorder.Color.black)
        }
        .segmentedPicker()
        #else
        ColorPicker("Color", selection: Binding {
            settings.border.color.cgColor
        } set: { color in
            guard let srgb = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
                  let c = srgb.components, c.count >= 3 else { return }
            settings.border.color = ExportBorder.Color(red: c[0], green: c[1], blue: c[2])
        }, supportsOpacity: false)
        #endif
    }

    // MARK: Summaries

    /// The long edge in pixels, which a print size alone doesn't show.
    private var sizeSummary: String {
        guard settings.isValid, let pixels = settings.longEdgePixels else { return "Enter a size above 0." }
        let length = pixels.formatted()
        return settings.unit.isPrintSize
            ? "\(length) pixels on the long edge. Photos smaller than this keep their size."
            : "Photos smaller than this keep their size."
    }

    /// The paper in pixels, then, once the first photo is known, the paper, the photo on it and
    /// each margin in inches or centimeters.
    private func paperSummary(photo: CGSize?) -> String {
        guard settings.resolution > 0 else { return "Enter a resolution above 0." }
        let inches = settings.paper.inches
        let short = Int((inches.short * settings.resolution).rounded()), long = Int((inches.long * settings.resolution).rounded())
        guard let photo else { return "\(short.formatted()) × \(long.formatted()) pixels." }
        let layout = settings.layout(for: photo)
        // Turned as the photo turns the paper.
        let pixels = "\(Int(layout.canvas.width).formatted()) × \(Int(layout.canvas.height).formatted()) pixels"
        let unit = settings.lengthUnit
        func length(_ pixels: CGFloat) -> String {
            let inches = Double(pixels) / settings.resolution
            let value = unit == .centimeters ? inches * 2.54 : inches
            return value.formatted(.number.precision(.fractionLength(0...(unit == .centimeters ? 1 : 2))))
        }
        func size(_ s: CGSize) -> String { "\(length(s.width)) × \(length(s.height)) \(unit.title)" }
        let p = layout.photo, c = layout.canvas
        return """
            Paper \(size(c)), \(pixels). Photo \(size(p.size)).
            Margins: top \(length(p.minY)), bottom \(length(c.height - p.maxY)), \
            left \(length(p.minX)), right \(length(c.width - p.maxX)) \(unit.title).
            """
    }

    private var colorHint: String {
        switch settings.colorSpace {
        case .sRGB: "Looks the same everywhere. Best for social media, the web and most print labs."
        case .displayP3: "Wider color for iPhone, iPad and Mac screens."
        case .adobeRGB: "Wider color for printers and print services that ask for it."
        }
    }
}

/// `image` inside the border or on the paper `settings` give it, in proportion to the export. Off
/// paper, the layout is worked out for the photo at its export long edge, or 2048 pixels for
/// Original, so rounding a small thumbnail's border to whole pixels doesn't change its look.
struct ExportBorderPreview: View {
    let image: CGImage
    let settings: ExportSettings

    var body: some View {
        let longEdge = Double(settings.longEdgePixels ?? 2048)
        let scale = longEdge / Double(max(image.width, image.height, 1))
        let photo = CGSize(width: max((Double(image.width) * scale).rounded(), 1), height: max((Double(image.height) * scale).rounded(), 1))
        let layout = settings.layout(for: photo)
        Canvas { context, size in
            let factor = size.width / layout.canvas.width
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(cgColor: settings.canvasColor.cgColor)))
            let p = layout.photo, whole = layout.photoSize
            // A photo that fills paper it nearly matches is trimmed evenly, as the export is.
            context.clip(to: Path(CGRect(x: p.minX * factor, y: p.minY * factor, width: p.width * factor, height: p.height * factor)))
            context.draw(Image(decorative: image, scale: 1),
                         in: CGRect(x: (p.midX - whole.width / 2) * factor, y: (p.midY - whole.height / 2) * factor,
                                    width: whole.width * factor, height: whole.height * factor))
        }
        .aspectRatio(layout.canvas.width / layout.canvas.height, contentMode: .fit)
        .frame(maxHeight: settings.isOnPaper ? 240 : 160)
        .padding(.vertical, 4)
        .accessibilityLabel(settings.isOnPaper ? "Print preview" : "Border preview")
    }
}

private extension View {
    /// Numbers only, on a touch screen's keyboard.
    @ViewBuilder func decimalKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.decimalPad)
        #else
        self
        #endif
    }
}
