import Foundation

// Where the settings are kept, and how the options window and the preview get them.
extension Settings {
    static let waitRange = 1.0...60.0
    static let usualWait = 2.0   // minutes; GNOME turns the screen off after 5, unless changed

    static var folder: URL {   // where every program keeps its settings
        #if os(Windows)
        return URL(fileURLWithPath: ProcessInfo.processInfo.environment["APPDATA"] ?? NSHomeDirectory())
        #else
        func place(_ name: String) -> URL? {
            ProcessInfo.processInfo.environment[name].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        }
        return place("XDG_CONFIG_HOME") ?? (place("HOME") ?? FileManager.default.homeDirectoryForCurrentUser).appendingPathComponent(".config")
        #endif
    }

    static var saved: [String: Any] {
        (try? Data(contentsOf: folder.appendingPathComponent("coderain/settings.json"))).flatMap(parse) ?? [:]
    }

    static func parse(_ data: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: data) as? [String: Any] }

    // Saved values can be edited outside the program, so anything out of range is corrected.
    init(_ saved: [String: Any]) {
        func value(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) -> Double { Self.value(saved[key], range, fallback) }
        let standard = Settings()
        self.init(
            cellWidth: value("cellWidth", Self.cellWidthRange, standard.cellWidth),
            flySpeed: value("flySpeed", Self.flySpeedRange, standard.flySpeed),
            rainSpeed: value("rainSpeed", Self.rainSpeedRange, standard.rainSpeed),
            hue: value("hue", Self.unitRange, standard.hue),
            saturation: value("saturation", Self.unitRange, standard.saturation),
            surprises: (saved["surprises"] as? String).flatMap(Surprises.init) ?? standard.surprises,
            greetsByName: saved["greetsByName"] as? Bool ?? standard.greetsByName,
            announcesUpdates: saved["announcesUpdates"] as? Bool ?? standard.announcesUpdates)
    }

    // How many minutes the computer has to be left alone.
    static var wait: Double { value(saved["wait"], waitRange, usualWait) }

    private static func value(_ saved: Any?, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        guard let number = (saved as? NSNumber)?.doubleValue, number.isFinite else { return fallback }
        return min(max(number, range.lowerBound), range.upperBound)
    }

    var values: [String: Any] {
        ["cellWidth": cellWidth, "flySpeed": flySpeed, "rainSpeed": rainSpeed, "hue": hue, "saturation": saturation,
         "surprises": surprises.rawValue, "greetsByName": greetsByName, "announcesUpdates": announcesUpdates]
    }

    // Everything the options window needs to know.
    static func describe() throws -> Data {
        let ranges = ["cellWidth": cellWidthRange, "flySpeed": flySpeedRange, "rainSpeed": rainSpeedRange, "hue": unitRange,
                      "saturation": unitRange, "wait": waitRange]
        return try JSONSerialization.data(withJSONObject: [
            "current": Settings(saved).values.merging(["wait": wait]) { $1 },
            "standard": Settings().values.merging(["wait": usualWait]) { $1 },
            "ranges": ranges.mapValues { [$0.lowerBound, $0.upperBound] },
            "version": version,
            "surprises": Surprises.allCases.map(\.rawValue),
            "startsByItself": Idle.isOn, "canStartByItself": Idle.isSupported,
        ], options: .sortedKeys)
    }

    // The same as NSColor's on the Mac.
    var trail: SIMD3<Float> {
        func part(_ offset: Double) -> Float {
            let k = (offset + hue * 6).truncatingRemainder(dividingBy: 6)
            return Float(1 - saturation * max(0, min(k, 4 - k, 1)))
        }
        return SIMD3(part(5), part(3), part(1))
    }
}
