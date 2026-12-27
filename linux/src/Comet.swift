import Foundation
import simd

// A comet of characters that crosses the screen while everything else almost stops. It comes from
// either side, at any angle, and leaves sparks along its way. Places are as in ScreenGlyph.
struct Comet {
    private static let ice = SIMD3<Float>(0.45, 0.80, 1.00)
    private static let ember = SIMD3<Float>(1.00, 0.50, 0.16)
    private static let enters = 0.9
    private static let slowest = 0.04
    private static let radius = 0.075

    let begun: Double
    let direction: SIMD2<Double>
    private let start: SIMD2<Double>
    private let speed, crossing: Double
    private let seed = UInt64.random(in: 1...1_000_000)

    // With a target, its line goes through there.
    init(begun: Double, aspect: Double, through target: SIMD2<Double>? = nil) {
        self.begun = begun
        let side = Bool.random() ? 1.0 : -1.0, edge = aspect + 0.12
        let from = Double.random(in: -0.95...0.95)
        // A flat line through the middle is the dullest, so its ends differ.
        var to = Double.random(in: -0.95...0.95)
        if abs(to - from) < 0.4 { to = from > 0 ? from - 0.8 : from + 0.8 }
        if let target = target { to = from + (target.y - from) * 2 * edge / (target.x * side + edge) }
        start = [-side * edge, from]
        let way = SIMD2(side * edge, to) - start
        direction = simd_normalize(way)
        crossing = .random(in: 2...4.5)
        speed = simd_length(way) / crossing
    }

    // When it has left the screen, and when its last sparks are out.
    var crossed: Double { Self.enters + crossing }
    var length: Double { crossed + 2.6 }

    // How fast everything else moves.
    func rate(at age: Double) -> Double {
        1 - (1 - Self.slowest) * (smooth(age, from: 0.1, to: 0.8) - smooth(age, from: crossed, to: crossed + 1))
    }

    // When it passes a place, and how far above its line that is.
    func passes(_ place: SIMD2<Double>) -> (time: Double, above: Double) {
        let way = place - start
        let along = way.x * direction.x + way.y * direction.y
        return (begun + Self.enters + along / speed, way.y * direction.x - way.x * direction.y)
    }

    func glyphs(now: Double) -> [ScreenGlyph] {
        let age = now - begun - Self.enters
        guard age > 0 else { return [] }
        let head = start + direction * speed * age, across = SIMD2(-direction.y, direction.x)
        var glyphs: [ScreenGlyph] = []
        func add(_ place: SIMD2<Double>, _ width: Double, _ colour: SIMD3<Float>, _ light: Double, _ angle: Double) {
            guard light > 0.01 else { return }
            glyphs.append(ScreenGlyph(centre: [Float(place.x), Float(place.y)], size: [Float(width), Float(width / 0.8)],
                                      colour: SIMD4(colour, Float(light)), angle: Float(angle), id: UInt32(glyphs.count)))
        }
        // The head is a ball of characters that turns as it flies.
        for i in 0..<60 {
            let out = (Double(i) / 60).squareRoot(), turn = Double(i) * 2.4 + age * 2.2
            let white = Float(1 - out)
            add(head + SIMD2(cos(turn), sin(turn)) * Self.radius * out, 0.034, Self.ice + (SIMD3<Float>(repeating: 1) - Self.ice) * white, 1.1 - 0.5 * out, turn)
        }
        // The tail widens and cools from ice to embers.
        for i in 0..<260 {
            let back = pow(chance(i, 1, seed), 1.4), sway = sin(age * 3 + back * 9 + Double(i)) * 0.012
            let spread = (chance(i, 2, seed) - 0.5) * (0.09 + 0.24 * back) + sway
            let warm = Float(smooth(back, from: 0.25, to: 0.8))
            add(head - direction * (0.04 + 1.05 * back) + across * spread, 0.036 - 0.016 * back, Self.ice + (Self.ember - Self.ice) * warm,
                0.9 * pow(1 - back, 1.3), (chance(i, 3, seed) - 0.5) * 1.6 + age * (chance(i, 4, seed) - 0.5))
        }
        // Sparks stay where they were shed, drift off and go out.
        for i in 0..<150 {
            let along = chance(i, 5, seed) * speed * crossing, since = age - along / speed
            guard since > 0 else { continue }
            let drift = (chance(i, 6, seed) - 0.5) * 0.7 * (1 - exp(-1.5 * since))
            add(start + direction * (along + 0.12 * since) + across * drift - SIMD2(0, 0.03 * since * since), 0.022, Self.ember, 0.9 * exp(-1.5 * since), since * 3 * (chance(i, 7, seed) - 0.5))
        }
        return glyphs
    }
}
