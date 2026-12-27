import Foundation
import simd

// One character drawn straight onto the screen. Places run from -1 to 1 up the screen, and as
// far as the shape of the screen across it.
struct ScreenGlyph {
    var centre: SIMD2<Float>
    var size: SIMD2<Float>
    var colour: SIMD4<Float>   // with its brightness last
    var angle: Float
    var id: UInt32
}

// A steady random number from 0 to 1 for a key.
func chance(_ key: Int, _ salt: Int, _ seed: UInt64) -> Double {
    var h = UInt64(truncatingIfNeeded: key &* 1_000_003 &+ salt) ^ (seed &* 0x9E37_79B9_7F4A_7C15)
    h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9
    h = (h ^ (h >> 27)) &* 0x94D0_49BB_1331_11EB
    return Double((h ^ (h >> 31)) >> 11) / Double(1 << 53)
}

// The time, made of falling characters. A comet can smash it.
struct Clock {
    private static let dots: [Character: [String]] = [
        "0": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
        "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
        "2": ["11110", "00001", "00001", "01110", "10000", "10000", "11111"],
        "3": ["11110", "00001", "00001", "01110", "00001", "00001", "11110"],
        "4": ["10010", "10010", "10010", "11111", "00010", "00010", "00010"],
        "5": ["11111", "10000", "10000", "11110", "00001", "00001", "11110"],
        "6": ["01110", "10000", "10000", "11110", "10001", "10001", "01110"],
        "7": ["11111", "00001", "00010", "00010", "00100", "00100", "00100"],
        "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
        "9": ["01110", "10001", "10001", "01111", "00001", "00001", "01110"],
        ":": ["0", "0", "1", "0", "1", "0", "0"],
    ]
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        let uses12Hours = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = uses12Hours ? "h:mm" : "HH:mm"
        return formatter
    }()

    let begun: Double
    let colour: SIMD3<Float>   // the same as the rain
    var hit: Comet?           // the comet on its way to it, if any
    private let seed = UInt64.random(in: 1...1_000_000)

    init(begun: Double, colour: SIMD3<Float>, hit: Comet? = nil) {
        self.begun = begun
        self.colour = colour
        self.hit = hit
    }

    private var leaves: Double { hit.map { $0.begun + $0.crossed - begun } ?? 6.2 }
    var length: Double { leaves + 1.8 }

    // The rain dims, so that the digits stand out.
    func rainLevel(at age: Double) -> Double {
        1 - 0.8 * (smooth(age, from: 0, to: 0.8) - smooth(age, from: leaves, to: leaves + 1.8))
    }

    func glyphs(now: Double, aspect: Double) -> [ScreenGlyph] {
        let age = now - begun
        let digits = Self.formatter.string(from: Date()).compactMap { Self.dots[$0] }
        let columns = 2 * (digits.reduce(0) { $0 + $1[0].count + 1 } - 1), rows = 14
        let width = min(1.5 * aspect / Double(columns), 0.96 * 0.8 / Double(rows)), height = width / 0.8
        var glyphs: [ScreenGlyph] = [], left = 0
        for digit in digits {
            for (line, dots) in digit.enumerated() {
                for (dot, isLit) in dots.enumerated() where isLit == "1" {
                    for part in 0..<4 {   // each dot is two characters wide and two high
                        let column = left + 2 * dot + part % 2, row = 2 * line + part / 2
                        let place = SIMD2((Double(column) + 0.5 - Double(columns) / 2) * width, (Double(rows) / 2 - Double(row) - 0.5) * height)
                        if let glyph = glyph(to: place, key: column * 64 + row, row: row, age: age, now: now, size: [Float(width), Float(height)]) {
                            glyphs.append(glyph)
                        }
                    }
                }
            }
            left += 2 * (digit[0].count + 1)
        }
        return glyphs
    }

    private func glyph(to target: SIMD2<Double>, key: Int, row: Int, age: Double, now: Double, size: SIMD2<Float>) -> ScreenGlyph? {
        // Lower rows land first, so the digits fill up from the bottom.
        let landing = 0.8 + 0.8 * chance(key, 1, seed) + 0.04 * Double(14 - row)
        let fallen = min(max((age - landing + 0.7) / 0.7, 0), 1)
        guard fallen > 0 else { return nil }
        var place = target, light = 1.0, angle = 0.0
        place.y += (1.2 - target.y) * (1 - fallen)
        if let comet = hit {
            // The comet's line goes first, and the rest shakes loose after it.
            let (passes, above) = comet.passes(target)
            let loose = now - passes - 1.1 * abs(above)
            if loose > 0 {
                let away = SIMD2(-comet.direction.y, comet.direction.x) * (above < 0 ? -1 : 1)
                let push = comet.direction * (0.25 + 0.7 * chance(key, 2, seed)) + away * (0.1 + 0.6 * chance(key, 3, seed))
                place += push * (1 - exp(-1.6 * loose)) - SIMD2(0, 0.22 * loose * loose)
                angle = (chance(key, 4, seed) - 0.5) * 9 * loose
                light = exp(-1.1 * loose)
            }
        } else {
            let leaving = max(age - (leaves - 0.4 + chance(key, 2, seed)), 0)
            place.y -= 1.8 * leaving * leaving
            light = max(1 - leaving, 0)
        }
        guard place.y > -1.2, light > 0.01 else { return nil }
        let flash = Float(fallen < 1 ? 0.8 : exp(-3 * (age - landing)))
        let lit = colour + (SIMD3<Float>(repeating: 1) - colour) * flash
        return ScreenGlyph(centre: [Float(place.x), Float(place.y)], size: size, colour: SIMD4(lit, Float(light)),
                           angle: Float(angle), id: UInt32(key))
    }
}
