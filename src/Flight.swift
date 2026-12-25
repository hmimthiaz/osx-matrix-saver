import Foundation
import simd

// Where the camera is and which way it faces. Angles are in radians.
struct CameraPose {
    var sideways: Double   // drift to the right, in seconds of normal-speed flight
    var yaw: Float         // positive looks right
    var pitch: Float
    var bank: Float        // positive leans right
}

// A winding flight that is different on every run. Adding waves whose lengths never line up
// gives smooth movement that does not visibly repeat.
struct CameraPath {
    static let steepestYaw: Float = 0.21   // about 12 degrees

    private static let surges: [(size: Double, rate: Double)] = [(0.35, 0.27), (0.25, 0.61), (0.15, 0.137)]
    private static let turns: [(size: Double, rate: Double)] = [(0.11, 0.24), (0.066, 0.55)]
    private let phases = (0..<7).map { _ in Double.random(in: 0..<(2 * .pi)) }

    // Distance flown at normal speed, which drifts between 0.25 and 1.75 times the average.
    func distance(at time: Double) -> Double {
        zip(Self.surges, phases).reduce(time) { total, wave in
            let (surge, phase) = wave
            return total + surge.size / surge.rate * (sin(surge.rate * time + phase) - sin(phase))
        }
    }

    func pose(at time: Double, distance: Double, flySpeed: Double) -> CameraPose {
        // The path winds with distance, not time, so the camera only turns as it flies.
        var sideways = 0.0, slope = 0.0, curve = 0.0
        for (turn, phase) in zip(Self.turns, phases[3...]) {
            let angle = turn.rate * distance + phase
            sideways += turn.size / turn.rate * sin(angle)
            slope += turn.size * cos(angle)
            curve -= turn.size * turn.rate * sin(angle)
        }

        // Face along the path, lean into each turn, and glance around a little.
        return CameraPose(
            sideways: sideways,
            yaw: Float(atan(slope) + 0.025 * sin(0.19 * time + phases[5])),
            pitch: Float(0.06 * sin(0.083 * time + phases[6])),
            bank: Float(0.11 * tanh(curve * 20) * min(flySpeed, 1)))
    }
}

// Adds up movement frame by frame, so changing a speed only affects what comes next.
struct Progress {
    private(set) var flown = 0.0    // in seconds of normal-speed flight
    private(set) var fallen = 0.0   // in seconds of normal-speed rain
    private var time = 0.0

    mutating func advance(to now: Double, along path: CameraPath, settings: Settings) {
        guard now > time else { return }
        flown += (path.distance(at: now) - path.distance(at: time)) * settings.flySpeed
        fallen += (now - time) * settings.rainSpeed
        time = now
    }
}

// A shape made of characters that appears ahead of the camera, turns and explodes: a box in the
// rain colour for Neo, or a golden ball for Agent Smith. Positions are measured in view depths,
// so they hold at any screen or character size.
struct Surprise {
    enum Kind: CaseIterable { case neo, smith }

    static let debrisTime = 2.6

    let kind: Kind
    let born: Double
    let fuse: Double
    let slowsTime: Bool
    var hasExploded = false
    let side = Int.random(in: 4...9)
    let spin = Double.random(in: 0.3...1.4) * (Bool.random() ? 1 : -1)
    let force = Double.random(in: 0.6...1.6)
    let seed = UInt32.random(in: 0..<100_000)
    let axis = simd_normalize(SIMD3<Float>(.random(in: -0.6...0.6), 1, .random(in: -0.6...0.6)))
    let forward: Double
    let sideways: Double
    let height: Double

    var count: Int {
        kind == .smith ? side * side * 5 : side * side * side
    }

    // Placed where the camera will be looking when it explodes. `reach` is half the width and
    // half the height of the view, one unit of distance away. `across` runs from -1 to 1.
    init(_ kind: Kind, across: Double, fuse: Double, slowsTime: Bool, at time: Double, flown: Double, along path: CameraPath, flySpeed: Double, reach: SIMD2<Double>) {
        self.kind = kind
        self.fuse = fuse
        self.slowsTime = slowsTime
        born = time
        let later = time + fuse
        let flownLater = flown + (path.distance(at: later) - path.distance(at: time)) * flySpeed
        let pose = path.pose(at: later, distance: flownLater, flySpeed: flySpeed)
        let ahead = Double.random(in: 0.14...0.32)
        forward = flownLater / 25 + ahead
        sideways = pose.sideways / 25
            + ahead * (tan(Double(pose.yaw)) + reach.x * across)
        height = ahead * reach.y * Double.random(in: -0.5...0.5)
    }

    func isFinished(at time: Double) -> Bool {
        time - born > fuse + Self.debrisTime
    }
}

func smooth(_ value: Double, from start: Double, to end: Double) -> Double {
    let x = min(max((value - start) / (end - start), 0), 1)
    return x * x * x * (x * (x * 6 - 15) + 10)
}

// Time almost stops while the camera swings around an explosion, then everything speeds up again.
// This runs on real time, as it is what slows the screensaver's own clock.
struct BulletTime {
    static let length = 8.0
    static let widestSwing = 0.45   // about 26 degrees

    let begun: Double
    let forward: Double     // the explosion's place, in view depths
    let sideways: Double
    let direction: Double   // 1 swings the view to the right, -1 to the left

    func clockRate(at now: Double) -> Double {
        let age = now - begun
        return 1 - 0.94 * (smooth(age, from: 0.05, to: 0.4) - smooth(age, from: 3.4, to: 4.4))
    }

    func swing(at now: Double) -> Double {
        let age = now - begun
        return direction * Self.widestSwing * (smooth(age, from: 0.1, to: 3.8) - smooth(age, from: 4, to: Self.length))
    }
}

// After Smith explodes, the columns around him turn gold, then slowly recover.
struct Takeover {
    static let length = 9.0

    let born: Double
    let forward: Double
    let sideways: Double

    func reach(at time: Double) -> Double {
        0.6 * smooth(time - born, from: -0.5, to: 3.5)
    }

    func strength(at time: Double) -> Double {
        1 - smooth(time - born, from: 5, to: Self.length)
    }
}

// Where the camera really is: on its path, or swung around an explosion. In view depths.
struct CameraView {
    var forward: Double
    var sideways: Double
    var yaw: Float
    var pitch: Float
    var bank: Float

    init(pose: CameraPose, flown: Double, bulletTime: BulletTime?, now: Double) {
        forward = flown / 25
        sideways = pose.sideways / 25
        yaw = pose.yaw
        pitch = pose.pitch
        bank = pose.bank
        guard let bulletTime = bulletTime else { return }

        // Turn the camera around the explosion, so it stays at the same spot on screen.
        // When the path turns the same way, swing less, so the rain always fills the view.
        let direction = bulletTime.direction
        let room = max(BulletTime.widestSwing - max(Double(yaw) * direction, 0), 0)
        let swing = direction * min(abs(bulletTime.swing(at: now)), room)
        let ahead = bulletTime.forward - forward, aside = bulletTime.sideways - sideways
        forward = bulletTime.forward - (ahead * cos(swing) - aside * sin(swing))
        sideways = bulletTime.sideways - (aside * cos(swing) + ahead * sin(swing))
        yaw += Float(swing)
    }
}
