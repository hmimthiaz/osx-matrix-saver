#if canImport(AppKit)
import AppKit
#else
import Foundation
#endif

// One character drawn flat on the screen. Must match the ScreenCharacter struct in the shader.
// Positions and sizes run from -1 to 1 across the screen.
struct ScreenCharacter {
    var centre: SIMD2<Float>
    var size: SIMD2<Float>
    var glyph: UInt32
    var light: Float
    var white: Float      // 0 for the rain colour, 1 for almost white
    var mirrored: Float
    var angle: Float = 0
}

// Something that takes over the screen for a while. Times are in real seconds.
protocol Show {
    var length: Double { get }
    func rainLevel(at age: Double) -> Double
    func clockRate(at age: Double) -> Double
    func characters(at age: Double, aspect: Double) -> [ScreenCharacter]
}

// The characters in the texture array: first those used in the rain, then those used for typing.
enum Glyphs {
    static let rain = Array("アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲン0123456789:.=*+-<>|")
    static let text = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz.,'!?-█")

    // Digits are only among the rain's characters.
    static func index(of character: Character) -> UInt32? {
        (text.firstIndex(of: character).map { rain.count + $0 } ?? rain.firstIndex(of: character)).map { UInt32($0) }
    }
}

// The rain cuts out and a message types itself, as on Neo's computer.
struct Message: Show {
    private struct Line {
        var characters: [Character]
        var typed: [Double]     // when each character appears
        var start: Double
        var end: Double
    }

    static let opening = ["Wake up, Neo...", "The Matrix has you...", "Follow the white rabbit.", "Knock, knock, Neo."]
    static let quotes = opening + [
        "You are the One.", "There is no spoon.", "Free your mind.", "Welcome to the real world.",
        "I know kung fu.", "Dodge this.", "What is real?", "Ignorance is bliss.", "Mr. Anderson...",
        "He is beginning to believe.", "The problem is choice.",
        "Everything that has a beginning has an end.",
    ]
    private static let returnTime = 1.0

    private let lines: [Line]
    let length: Double

    static func random(greetsByName: Bool) -> Message {
        if Int.random(in: 0..<5) == 0 { return Message(opening) }
        return Message([(greetsByName ? quotes + personal : quotes).randomElement()!])
    }

    // Greets the person using this computer, if their name can be typed. On Linux, commas and other details can follow it.
    private static var personal: [String] {
        guard let name = NSFullUserName().split(whereSeparator: { $0 == " " || $0 == "," }).first,
              name.allSatisfy({ Glyphs.index(of: $0) != nil }) else { return [] }
        return ["Wake up, \(name)..."]
    }

    init(_ texts: [String]) {
        var time = 0.2
        lines = texts.map { text in
            let start = time
            time += 0.5   // the cursor blinks on its own first
            let typed: [Double] = text.map { character in
                time += character == " " || character == "," ? .random(in: 0.06...0.14) : .random(in: 0.025...0.085)
                return time
            }
            time += 1.3
            return Line(characters: Array(text), typed: typed, start: start, end: time)
        }
        length = time + Self.returnTime
    }

    func rainLevel(at age: Double) -> Double {
        smooth(age, from: length - Self.returnTime, to: length)
    }

    // The flight waits while the screen is clear.
    func clockRate(at age: Double) -> Double {
        rainLevel(at: age)
    }

    func characters(at age: Double, aspect: Double) -> [ScreenCharacter] {
        guard let line = lines.first(where: { age >= $0.start && age < $0.end }) else { return [] }
        let left = -0.86, top = 0.66, spacing = 0.56
        let widest = 1.72 / (Double(line.characters.count + 1) * spacing)
        let width = min(0.13 * 0.8 / aspect, widest)
        let size = SIMD2(Float(width), Float(width * aspect / 0.8))

        func place(_ character: Character, _ position: Int, light: Double, white: Double) -> ScreenCharacter? {
            Glyphs.index(of: character).map {
                ScreenCharacter(centre: SIMD2(Float(left + (Double(position) + 0.5) * width * spacing), Float(top)),
                                size: size, glyph: $0, light: Float(light), white: Float(white), mirrored: 0)
            }
        }

        let count = line.typed.filter { $0 <= age }.count
        var result = (0..<count).compactMap { i in
            place(line.characters[i], i, light: 1, white: 0.7 * exp(-6 * (age - line.typed[i])))
        }
        let typing = count > 0 && count < line.typed.count
        if typing || (age - line.start).truncatingRemainder(dividingBy: 0.9) < 0.5 {
            place("█", count, light: 0.8, white: 0).map { result.append($0) }
        }
        return result
    }
}

// Characters fall out of the rain, lock together into the time, then crumble away. Or they wait
// for a bullet to knock them to pieces.
final class ClockFace: Show {
    // A bullet on its way: when it was fired, as an age of this clock, and the screen it crosses.
    struct Hit {
        let shot: Shot
        let fired: Double
        let frame: CGRect
    }

    private let waits: Bool
    var hit: Hit?

    init(waits: Bool = false) { self.waits = waits }

    // When it starts to go. The rain is back soon after.
    private var leaves: Double {
        guard waits else { return 6.2 }
        return hit.map { $0.fired + $0.shot.release } ?? .infinity
    }
    var length: Double { leaves + (waits ? 2.8 : 1.8) }
    private static let rows = 18
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        let uses12Hours = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = uses12Hours ? "h:mm" : "HH:mm"
        return formatter
    }()

    private let seed = UInt64.random(in: 0...UInt64(UInt32.max))
    private var text = ""
    private var columns = 0
    private var cells: [(column: Int, row: Int)] = []

    func rainLevel(at age: Double) -> Double {
        1 - 0.8 * (smooth(age, from: 0, to: 0.8) - (leaves < .infinity ? smooth(age, from: leaves, to: leaves + 1.8) : 0))
    }

    func clockRate(at age: Double) -> Double { 1 }

    func characters(at age: Double, aspect: Double) -> [ScreenCharacter] {
        let now = Self.formatter.string(from: Date())
        if now != text { drawFace(now) }
        guard columns > 0 else { return [] }

        let width = min(1.5 / Double(columns), 1.2 * 0.8 / (Double(Self.rows) * aspect))
        let height = width * aspect / 0.8
        let size = SIMD2(Float(width), Float(height))

        return cells.compactMap { cell in
            let x = (Double(cell.column) + 0.5 - Double(columns) / 2) * width
            let target = (Double(Self.rows) / 2 - Double(cell.row) - 0.5) * height
            let key = cell.column * 64 + cell.row

            // Lower rows land first, so the digits fill up from the bottom.
            let landing = 0.8 + 0.8 * chance(key, 1) + 0.04 * Double(Self.rows - cell.row)
            let fallen = min(max((age - landing + 0.7) / 0.7, 0), 1)
            let leaving = waits ? 0 : max(age - (leaves - 0.4 + chance(key, 2)), 0)
            let y = target + (1.2 - target) * (1 - fallen) - 1.8 * leaving * leaving
            guard fallen > 0, y > -1.2 else { return nil }

            let flash = fallen < 1 ? 0.8 : exp(-3 * (age - landing))
            let tick = Int(age * (0.4 + 2 * chance(key, 3)) + 9 * chance(key, 4))
            let debris = hit.flatMap { self.debris(from: SIMD2(x, y), key: key, at: age, hit: $0) }
            return ScreenCharacter(
                centre: SIMD2(Float(x), Float(y)) + (debris?.moved ?? .zero), size: size,
                glyph: UInt32(chance(key, 5 + tick) * Double(Glyphs.rain.count)),
                light: debris?.light ?? Float(max(1 - leaving, 0)),
                white: Float(max(flash, 0.12, debris?.flash ?? 0)), mirrored: 1, angle: debris?.angle ?? 0)
        }
    }

    // Where the bullet has thrown a character, or nil if it has not been reached yet. The bullet
    // punches through its line, and the shock then shakes the rest loose.
    private func debris(from place: SIMD2<Double>, key: Int, at age: Double, hit: Hit) -> (moved: SIMD2<Float>, light: Float, flash: Double, angle: Float)? {
        let shot = hit.shot, half = SIMD2(Double(hit.frame.width), Double(hit.frame.height)) / 2
        let point = SIMD2(Double(hit.frame.midX), Double(hit.frame.midY)) + place * half
        let passed = shot.passes(point), now = age - hit.fired
        let struck = passed.age + 1.1 * abs(passed.above) * (0.8 + 0.4 * chance(key, 100))
        guard now > struck else { return nil }

        let gone = shot.debrisClock(at: now) - shot.debrisClock(at: struck)
        let close = exp(-pow(passed.above / 0.12, 2))
        let along = shot.direction, up = SIMD2(-along.y, along.x) * (along.x > 0 ? 1 : -1)
        let forwards = 0.05 + (0.12 + 0.5 * chance(key, 101)) * (0.25 + 0.75 * close)
        let sideways = (passed.above > 0 ? 1 : -1) * (0.04 + 0.2 * close * chance(key, 102)) + 0.16 * (chance(key, 103) - 0.5)
        var moved = (along * forwards + up * sideways) * shot.force * (1 - exp(-1.7 * gone))
        moved.y -= 0.22 * gone * gone
        let fade = 1 - smooth(gone, from: 0.9, to: 1.8 + chance(key, 104))
        return (SIMD2<Float>(moved * shot.scale / half), Float(fade), exp(-9 * gone),
                Float(gone * (chance(key, 105) - 0.5) * 12 * shot.force))
    }

    private func drawFace(_ time: String) {
        text = time
        (columns, cells) = clockCells(for: time, rows: Self.rows)
    }

    // A fixed random number from 0 up to 1 for each character.
    private func chance(_ key: Int, _ salt: Int) -> Double {
        var x = seed &+ UInt64(key) &* 0x9E3779B97F4A7C15 &+ UInt64(salt) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        return Double((x ^ (x >> 31)) >> 11) / 9007199254740992
    }
}

#if canImport(AppKit)
// Draws the time at one pixel per character and keeps the pixels that are lit.
private func clockCells(for time: String, rows: Int) -> (columns: Int, lit: [(column: Int, row: Int)]) {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 23, weight: .bold)
    let label = NSAttributedString(string: time, attributes: [.font: font, .foregroundColor: NSColor.white])
    let stretch = 1.25   // characters are taller than they are wide
    let columns = Int((label.size().width * stretch).rounded(.up))
    guard let context = CGContext(
            data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
          let data = context.data else { return (0, []) }
    context.scaleBy(x: stretch, y: 1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    label.draw(at: NSPoint(x: 0, y: 1 + font.descender))
    NSGraphicsContext.restoreGraphicsState()

    let pixels = data.bindMemory(to: UInt8.self, capacity: columns * rows)
    var lit: [(column: Int, row: Int)] = []
    for row in 0..<rows {
        for column in 0..<columns where pixels[row * columns + column] > 110 { lit.append((column, row)) }
    }
    return (columns, lit)
}
#endif
