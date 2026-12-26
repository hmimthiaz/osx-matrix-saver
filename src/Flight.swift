import Foundation
import simd

// Where the camera is and which way it faces. Angles are in radians.
struct CameraPose {
    var sideways: Double   // drift to the right, in seconds of normal-speed flight
    var height: Double     // and up, away from the usual level
    var yaw: Float         // positive looks right
    var pitch: Float
    var bank: Float        // positive leans right
}

// A winding flight that is different on every run. Adding waves whose lengths never line up
// gives smooth movement that does not visibly repeat.
struct CameraPath {
    static let secondsPerDepth = 25.0   // to fly as far as the camera can see, at normal speed

    private static let surges: [(size: Double, rate: Double)] = [(0.35, 0.27), (0.25, 0.61), (0.15, 0.137)]
    private static let turns: [(size: Double, rate: Double)] = [(0.11, 0.24), (0.066, 0.55)]
    private let phases = (0..<7).map { _ in Double.random(in: 0..<(2 * .pi)) }

    // A movement added to the winding path, for progress from 0 to 1.
    private struct Detour {
        let start: Double
        let length: Double
        let sideways: (Double) -> Double
        let height: (Double) -> Double

        func progress(at distance: Double) -> Double {
            min(max((distance - start) / length, 0), 1)
        }
    }
    private var detour: Detour?
    private var shift = 0.0   // left over from earlier detours

    // Both must start at 0, and ease in and out of each end so the camera never jerks. The height
    // must also end at 0.
    mutating func addDetour(from start: Double, length: Double,
                            sideways: @escaping (Double) -> Double, height: @escaping (Double) -> Double) {
        shift += detour?.sideways(1) ?? 0
        detour = Detour(start: start, length: length, sideways: sideways, height: height)
    }

    // A new detour before the last one is over would make the camera jump.
    func isOnDetour(at distance: Double) -> Bool {
        detour.map { distance < $0.start + $0.length } ?? false
    }

    func height(at distance: Double) -> Double {
        detour.map { $0.height($0.progress(at: distance)) } ?? 0
    }

    // How far the path has drifted to the right at this distance.
    func sideways(at distance: Double) -> Double {
        zip(Self.turns, phases[3...]).reduce(shift + (detour.map { $0.sideways($0.progress(at: distance)) } ?? 0)) { total, wave in
            let (turn, phase) = wave
            return total + turn.size / turn.rate * sin(turn.rate * distance + phase)
        }
    }

    // Distance flown at normal speed, which drifts between 0.25 and 1.75 times the average.
    func distance(at time: Double) -> Double {
        zip(Self.surges, phases).reduce(time) { total, wave in
            let (surge, phase) = wave
            return total + surge.size / surge.rate * (sin(surge.rate * time + phase) - sin(phase))
        }
    }

    func pose(at time: Double, distance: Double, flySpeed: Double) -> CameraPose {
        // The path winds with distance, not time, so the camera only turns as it flies.
        // Looking at a stretch of it, and a little ahead, eases the camera into and out of bends.
        let reach = 1.6, middle = distance + 0.5
        let before = sideways(at: middle - reach), after = sideways(at: middle + reach)
        let slope = (after - before) / (2 * reach)
        let curve = (after - 2 * sideways(at: middle) + before) / (reach * reach)
        let climb = (height(at: middle + reach) - height(at: middle - reach)) / (2 * reach)

        // Face along the path, lean into each turn, and glance around a little.
        return CameraPose(
            sideways: sideways(at: distance),
            height: height(at: distance),
            yaw: Float(atan(slope) + 0.025 * sin(0.19 * time + phases[5])),
            pitch: Float(atan(climb) + 0.06 * sin(0.083 * time + phases[6])),
            bank: Float(0.11 * tanh(curve * 12) * min(flySpeed, 1)))
    }
}

// Adds up movement frame by frame, so changing a speed only affects what comes next.
struct Progress {
    private(set) var flown = 0.0    // in seconds of normal-speed flight
    private(set) var fallen = 0.0   // in seconds of normal-speed rain
    private var time = 0.0
    private var surging = 1.0       // 0 holds a steady speed

    // `flight` below 1 holds the camera back while the rain goes on.
    mutating func advance(to now: Double, along path: CameraPath, settings: Settings, isSteady: Bool, flight: Double) {
        guard now > time else { return }
        let elapsed = now - time
        surging = isSteady ? max(surging - elapsed / 6, 0) : min(surging + elapsed / 6, 1)
        let surged = path.distance(at: now) - path.distance(at: time)
        flown += (elapsed + (surged - elapsed) * surging) * settings.flySpeed * flight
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
    private(set) var fuse: Double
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
    private var struck: (by: Shot, at: Double, push: SIMD3<Double>)?

    var count: Int {
        kind == .smith ? side * side * 5 : side * side * side
    }

    // Placed where the camera will be looking when it explodes. `reach` is half the width and
    // half the height of the view, one unit of distance away. `across` runs from -1 to 1.
    // `waits` is for one that a bullet will set off at about that time.
    init(_ kind: Kind, across: Double, fuse: Double, waits: Bool = false, slowsTime: Bool, at time: Double, flown: Double, along path: CameraPath, flySpeed: Double, reach: SIMD2<Double>) {
        self.kind = kind
        self.fuse = waits ? Self.waits : fuse
        self.slowsTime = slowsTime
        born = time
        let later = time + fuse
        let flownLater = flown + (path.distance(at: later) - path.distance(at: time)) * flySpeed
        let pose = path.pose(at: later, distance: flownLater, flySpeed: flySpeed)
        let ahead = Double.random(in: 0.14...0.32)
        forward = flownLater / CameraPath.secondsPerDepth + ahead
        sideways = pose.sideways / CameraPath.secondsPerDepth
            + ahead * (tan(Double(pose.yaw)) + reach.x * across)
        height = ahead * reach.y * Double.random(in: -0.5...0.5)
    }

    // One that waits for a bullet never goes off by itself.
    static let waits = 1e6

    // `facing` is the camera's yaw. The debris is carried along with the bullet.
    mutating func strike(by shot: Shot, at time: Double, facing yaw: Double) {
        fuse = time - born
        hasExploded = true
        let along = shot.direction * shot.force * shot.away * 0.5
        struck = (shot, shot.strikes ?? 0, SIMD3(along.x * cos(yaw), along.y, -along.x * sin(yaw)))
    }

    var isStruck: Bool { struck != nil }
    var push: SIMD3<Double> { struck?.push ?? .zero }   // in view depths

    // `shotAge` is the age of the bullet that struck it.
    func age(at time: Double, shotAge: Double?) -> Double {
        guard let struck = struck else { return time - born }
        guard let shotAge = shotAge else { return fuse + Self.debrisTime + 1 }
        return fuse + max(struck.by.debrisClock(at: shotAge) - struck.by.debrisClock(at: struck.at), 0)
    }

    func isFinished(at time: Double, shotAge: Double?) -> Bool {
        age(at: time, shotAge: shotAge) > fuse + Self.debrisTime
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
    var height: Double
    var yaw: Float
    var pitch: Float
    var bank: Float

    init(pose: CameraPose, flown: Double, bulletTime: BulletTime?, now: Double) {
        forward = flown / CameraPath.secondsPerDepth
        sideways = pose.sideways / CameraPath.secondsPerDepth
        height = pose.height / CameraPath.secondsPerDepth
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

    // Where something is as the camera sees it: to the right, up and ahead.
    func place(of thing: SIMD3<Double>) -> SIMD3<Double> {
        let turn = simd_quatd(angle: Double(bank), axis: [0, 0, 1]) * simd_quatd(angle: Double(pitch), axis: [1, 0, 0])
            * simd_quatd(angle: -Double(yaw), axis: [0, 1, 0])
        return turn.act(thing - SIMD3(sideways, 0, forward))
    }
}
