import ProofKit
import SwiftUI

/// The export sheet's choices, in both apps: format and quality, size, color space, border and Remove
/// Location. Each app puts these sections in its own `Form`, with its own destinations and
/// buttons around them.
public struct ExportSettingsForm: View {
    @Binding var settings: ExportSettings
    /// The first photo's thumbnail, shown inside the border while one is chosen.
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
                Text("Original").tag(ExportSettings.Size.original)
                Text("Long Edge").tag(ExportSettings.Size.longEdge)
            }
            .segmentedPicker()
            if settings.size == .longEdge {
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
                    ExportBorderPreview(image: preview, border: settings.border)
                        .frame(maxWidth: .infinity)
                }
                Picker("Ratio", selection: $settings.border.shape) {
                    ForEach(ExportBorder.Shape.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                LabeledContent("Thickness") {
                    HStack {
                        Slider(value: thickness, in: Double(ExportBorder.thicknessRange.lowerBound)...Double(ExportBorder.thicknessRange.upperBound),
                               step: 1)
                            .tint(.sliderFill)
                        Text(settings.border.thickness, format: .number)
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                borderColor
                Text("Added around the photo. Size sets the photo, not the border.")
                    .foregroundStyle(.secondary)
            }
        }
        Section {
            Toggle("Remove Location", isOn: $settings.removesLocation)
                .toggleStyle(.switch)
                .tint(.highlight)
        }
    }

    private var thickness: Binding<Double> {
        Binding { Double(settings.border.thickness) } set: { settings.border.thickness = Int($0.rounded()) }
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

    /// The long edge in pixels, which a print size alone doesn't show.
    private var sizeSummary: String {
        guard settings.isValid, let pixels = settings.longEdgePixels else { return "Enter a size above 0." }
        let length = pixels.formatted()
        return settings.unit.isPrintSize
            ? "\(length) pixels on the long edge. Photos smaller than this keep their size."
            : "Photos smaller than this keep their size."
    }

    private var colorHint: String {
        switch settings.colorSpace {
        case .sRGB: "Looks the same everywhere. Best for social media, the web and most print labs."
        case .displayP3: "Wider color for iPhone, iPad and Mac screens."
        case .adobeRGB: "Wider color for printers and print services that ask for it."
        }
    }
}

/// `image` inside `border`, in proportion to the export. The layout is worked out for a photo with a
/// 2048-pixel long edge, so rounding a small thumbnail's border to whole pixels doesn't change its look.
struct ExportBorderPreview: View {
    let image: CGImage
    let border: ExportBorder

    var body: some View {
        let scale = 2048 / Double(max(image.width, image.height, 1))
        let photo = CGSize(width: (Double(image.width) * scale).rounded(), height: (Double(image.height) * scale).rounded())
        let (canvas, origin) = border.layout(for: photo)
        Canvas { context, size in
            let factor = size.width / canvas.width
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(cgColor: border.color.cgColor)))
            context.draw(Image(decorative: image, scale: 1),
                         in: CGRect(x: origin.x * factor, y: origin.y * factor,
                                    width: photo.width * factor, height: photo.height * factor))
        }
        .aspectRatio(canvas.width / canvas.height, contentMode: .fit)
        .frame(maxHeight: 160)
        .padding(.vertical, 4)
        .accessibilityLabel("Border preview")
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
