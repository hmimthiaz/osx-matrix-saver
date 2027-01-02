import SwiftUI

// The panel behind the Options button in System Settings.
struct SettingsPanel: View {
    @State var settings: Settings
    @State private var newVersion = Updates.available
    let onSave: (Settings) -> Void
    let onCancel: () -> Void

    private static let colours: [(name: String, hue: Double, saturation: Double)] = [
        ("Green", Settings().hue, Settings().saturation),
        ("Cyan", 0.50, 0.9), ("Blue", 0.60, 0.8), ("Purple", 0.77, 0.7),
        ("Pink", 0.90, 0.7), ("Red", 0.0, 0.9), ("Amber", 0.09, 0.9), ("White", 0.38, 0.0),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LivePreview(settings: settings)
                .frame(width: 440, height: 220)
                .cornerRadius(8)

            slider("Character size", $settings.cellWidth, Settings.cellWidthRange, "Small", "Large")
            slider("Camera speed", $settings.flySpeed, Settings.flySpeedRange, "Still", "Fast")
            slider("Rain speed", $settings.rainSpeed, Settings.rainSpeedRange, "Slow", "Fast")

            HStack(spacing: 10) {
                label("Colour")
                ForEach(Self.colours, id: \.name) { colour in
                    Button {
                        settings.hue = colour.hue
                        settings.saturation = colour.saturation
                    } label: {
                        swatch(colour.hue, colour.saturation)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityLabel(colour.name)
                    .help(colour.name)
                }
            }
            slider("Hue", $settings.hue, Settings.unitRange, "", "")
            slider("Colour strength", $settings.saturation, Settings.unitRange, "White", "Full")

            HStack(spacing: 10) {
                label("Surprises")
                Picker("Surprises", selection: $settings.surprises) {
                    ForEach(Settings.Surprises.allCases, id: \.self) { choice in
                        Text(choice.rawValue.capitalized).tag(choice)
                    }
                }
                .pickerStyle(SegmentedPickerStyle())
                .labelsHidden()
                .help("Exploding boxes and golden balls, typed messages and the time")
            }
            HStack(spacing: 10) {
                label("")
                Toggle("Greet me by name", isOn: $settings.greetsByName)
                    .disabled(settings.surprises == .off)
                    .help("Some typed messages use your first name, even while the screen is locked")
            }
            HStack(spacing: 10) {
                label("")
                Toggle("Tell me about new versions", isOn: $settings.announcesUpdates)
                    .help("Checks GitHub at most once a day. Nothing is downloaded or installed")
            }

            HStack {
                Button("Restore Defaults") { settings = Settings() }
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("OK") { onSave(settings) }.keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)

            Divider()
            if settings.announcesUpdates, let version = newVersion { updateNote(version) }
            credits
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            if settings.announcesUpdates { Updates.check { newVersion = Updates.available } }
        }
    }

    private func updateNote(_ version: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Color.green).frame(width: 7, height: 7)
            Text("Version \(version) is available")
            Spacer()
            Link("How to update", destination: Updates.instructions)
        }
        .font(.callout)
    }

    private var credits: some View {
        HStack(spacing: 0) {
            Text("Matrix Saver \(Updates.installed) by ").foregroundColor(.secondary)
            Link("Imthiaz Rafiq", destination: URL(string: "https://www.imthi.com/")!)
            Spacer()
            Link("View on GitHub", destination: URL(string: "https://github.com/hmimthiaz/osx-matrix-saver")!)
        }
        .font(.caption)
    }

    private func label(_ text: String) -> some View {
        Text(text).frame(width: 110, alignment: .trailing)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        _ low: String, _ high: String) -> some View {
        HStack(spacing: 10) {
            label(title)
            Text(low).font(.caption).foregroundColor(.secondary).frame(width: 36, alignment: .trailing)
            Slider(value: value, in: range).accessibilityLabel(title)
            Text(high).font(.caption).foregroundColor(.secondary).frame(width: 36, alignment: .leading)
        }
    }

    private func swatch(_ hue: Double, _ saturation: Double) -> some View {
        let selected = settings.hue == hue && settings.saturation == saturation
        return Circle()
            .fill(Color(hue: hue, saturation: saturation, brightness: 1))
            .frame(width: 22, height: 22)
            .overlay(Circle().stroke(Color.primary.opacity(selected ? 0.9 : 0.2), lineWidth: selected ? 3 : 1))
    }
}

private struct LivePreview: NSViewRepresentable {
    let settings: Settings

    func makeNSView(context: Context) -> NSView {
        guard let view = MatrixSaverView(frame: NSRect(x: 0, y: 0, width: 440, height: 220), isPreview: true) else {
            return NSView()
        }
        view.startAnimation()
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? MatrixSaverView)?.settings = settings
    }

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        (view as? MatrixSaverView)?.stopAnimation()
    }
}
