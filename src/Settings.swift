#if canImport(AppKit)
import AppKit
import ScreenSaver
#endif

struct Settings: Equatable {
    enum Surprises: String, CaseIterable {
        case off, sometimes, often

        // Seconds between one surprise and the next.
        var wait: ClosedRange<Double>? {
            switch self {
            case .off: return nil
            case .sometimes: return 25...90
            case .often: return 6...20
            }
        }

        // Seconds between one takeover of the whole screen and the next.
        var showWait: ClosedRange<Double>? {
            switch self {
            case .off: return nil
            case .sometimes: return 45...120
            case .often: return 15...35
            }
        }

        // Seconds of open rain after one corridor or street, before the next starts to form.
        var structureWait: ClosedRange<Double>? {
            switch self {
            case .off: return nil
            case .sometimes: return 90...180
            case .often: return 30...60
            }
        }

        // Seconds between one bullet and the next. They are meant to be rare.
        var shotWait: ClosedRange<Double>? {
            switch self {
            case .off: return nil
            case .sometimes: return 600...900
            case .often: return 300...480
            }
        }
    }

    static let cellWidthRange = 8.0...32.0
    static let flySpeedRange = 0.0...3.0
    static let rainSpeedRange = 0.25...3.0
    static let unitRange = 0.0...1.0

    var cellWidth = 14.0    // character width in points at a middle distance
    var flySpeed = 1.0      // average camera speed; 0 stops the forward movement
    var rainSpeed = 1.0
    var hue = 0.38
    var saturation = 0.9
    var surprises = Surprises.sometimes
    var greetsByName = false   // the message can appear on a locked screen, so people opt in
    var announcesUpdates = true   // only the Mac version checks for updates so far
}

#if canImport(AppKit)
extension Settings {
    var trail: SIMD3<Float> {
        let colour = NSColor(deviceHue: hue, saturation: saturation, brightness: 1, alpha: 1)
        return SIMD3(Float(colour.redComponent), Float(colour.greenComponent), Float(colour.blueComponent))
    }

    static var store: UserDefaults? {
        Bundle(for: MatrixSaverView.self).bundleIdentifier.flatMap { ScreenSaverDefaults(forModuleWithName: $0) }
    }

    // Saved values can be edited outside the app, so anything out of range is corrected.
    static func load(from store: UserDefaults?) -> Settings {
        func value(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            guard let saved = store?.object(forKey: key) as? Double, saved.isFinite else { return fallback }
            return min(max(saved, range.lowerBound), range.upperBound)
        }
        let standard = Settings()
        return Settings(
            cellWidth: value("cellWidth", cellWidthRange, standard.cellWidth),
            flySpeed: value("flySpeed", flySpeedRange, standard.flySpeed),
            rainSpeed: value("rainSpeed", rainSpeedRange, standard.rainSpeed),
            hue: value("hue", unitRange, standard.hue),
            saturation: value("saturation", unitRange, standard.saturation),
            surprises: store?.string(forKey: "surprises").flatMap(Surprises.init) ?? standard.surprises,
            greetsByName: store?.object(forKey: "greetsByName") as? Bool ?? standard.greetsByName,
            announcesUpdates: store?.object(forKey: "announcesUpdates") as? Bool ?? standard.announcesUpdates)
    }

    func save(to store: UserDefaults?) {
        store?.set(cellWidth, forKey: "cellWidth")
        store?.set(flySpeed, forKey: "flySpeed")
        store?.set(rainSpeed, forKey: "rainSpeed")
        store?.set(hue, forKey: "hue")
        store?.set(saturation, forKey: "saturation")
        store?.set(surprises.rawValue, forKey: "surprises")
        store?.set(greetsByName, forKey: "greetsByName")
        store?.set(announcesUpdates, forKey: "announcesUpdates")
        store?.synchronize()
    }
}
#endif
