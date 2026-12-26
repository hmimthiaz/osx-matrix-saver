import Foundation
import simd

// Must match the Shot struct in the shader. Sizes and places across or up the view are slopes,
// so they hold at any distance.
struct ShotUniforms {
    var origin: SIMD2<Float> = .zero   // where the camera was when the bullet came in, from the camera
    var facing: SIMD2<Float> = [0, 1]  // sine and cosine of its yaw then
    var start: Float = 0     // where the tip would be at age zero, and how fast it crosses
    var speed: Float = 1
    var height: Float = 0    // its line: the height in the middle of the view, and the slope
    var tilt: Float = 0
    var away: Float = 1
    var size: Float = 0      // the bullet's length
    var gap: Float = 0       // the most it clears above and below its line
    var force: Float = 0     // how hard the characters are thrown
    var release: Float = 0   // the age at which time speeds up again
    var age: Float = -1      // below zero when there is no bullet
    var fallen: Float = 0
    var fallRate: Float = 0
    var isGold: UInt32 = 1   // otherwise it has the colour of the rain
    var seed: UInt32 = 0
}

// A bullet that crosses in slow motion, from either side, and shatters the rain in its way.
// Screens that stand side by side share one, so it leaves one screen and enters the next.
struct Shot {
    static let bulletCharacters = 16 * 14   // must match the shader
    static let rowsPerColumn = 44           // as must this
    private static let enters = 0.9
    private static let slowest = 0.03

    // Its line across the desktop, in points.
    let start: Double
    let speed: Double     // below zero when it flies to the left
    private(set) var middle: SIMD2<Double>
    private(set) var tilt: Double
    let scale: Double     // points for a slope of 1, on the smallest screen
    let pace: Double      // from 0 for a slow bullet to 1 for a fast one
    let release: Double
    private(set) var away = Double.random(in: 0.13...0.2)   // in view depths
    private(set) var strikes: Double?   // the age at which it hits what it was aimed at
    private var isGold = true
    private let frames: [CGRect]
    let seed = UInt32.random(in: 0..<100_000)

    // `viewSlope` is half the height of a view, one unit of distance away.
    // Fails when the screens stand so unevenly that no line could cross them all in view.
    init?(across frames: [CGRect], viewSlope: Double) {
        guard let ends = Self.randomEnds(frames) else { return nil }
        self.frames = frames
        let left = Double(frames.map(\.minX).min()!), right = Double(frames.map(\.maxX).max()!)
        let isShared = frames.count > 1
        scale = Double(frames.map(\.height).min()!) / 2 / viewSlope
        pace = Double.random(in: 0...1)
        let fliesRight = Bool.random()
        speed = scale * (0.5 + 1.1 * pace) * (isShared ? 1.5 : 1) * (fliesRight ? 1 : -1)
        tilt = (ends.right - ends.left) / (right - left)
        middle = SIMD2((left + right) / 2, (ends.left + ends.right) / 2)
        start = fliesRight ? left - 0.08 * scale : right + 0.08 * scale
        release = Self.enters + (right - left + 0.38 * scale) / abs(speed)
    }

    var force: Double { 0.45 + 1.25 * pace }

    // The way it flies, across and up.
    var direction: SIMD2<Double> { simd_normalize(SIMD2(1, tilt)) * (speed > 0 ? 1 : -1) }

    // Aiming can wait until just before the bullet comes into view, when the camera has almost
    // stopped, so it never misses.
    static let aims = 0.85

    mutating func aim(at target: SIMD2<Double>, away: Double, isGold: Bool) {
        self.isGold = isGold
        if let ends = Self.randomEnds(frames, through: target) {
            let left = Double(frames.map(\.minX).min()!), right = Double(frames.map(\.maxX).max()!)
            tilt = (ends.right - ends.left) / (right - left)
        } else {
            tilt = 0
        }
        middle = target
        self.away = away
        strikes = Self.enters + (target.x - start) / speed
    }

    // The age at which the tip passes a place on the desktop, and how far above the line it is, as a slope.
    func passes(_ point: SIMD2<Double>) -> (age: Double, above: Double) {
        let up = point.y - middle.y - tilt * (point.x - middle.x), stretch = 1 + tilt * tilt
        let nearest = point.x + up * tilt / stretch
        return (Self.enters + (nearest - start) / speed, up / sqrt(stretch) / scale)
    }

    // Debris drifts while time is slow, then speeds up with everything else. Must match the shader.
    func debrisClock(at age: Double) -> Double {
        let late = max(age - release, 0)
        return 0.32 * age + 0.68 * (late < 1 ? 0.5 * late * late : late - 0.5)
    }

    // The heights at which the line meets the far left and far right. They can be a little above
    // or below the screen, so some bullets come in through the top or the bottom.
    // There may be no such line, so this gives up in the end.
    private static func randomEnds(_ frames: [CGRect], through target: SIMD2<Double>? = nil) -> (left: Double, right: Double)? {
        let first = frames.min { $0.minX < $1.minX }!, last = frames.max { $0.maxX < $1.maxX }!
        for _ in 0..<1000 {
            let from = Double.random(in: -0.2...1.2)
            var to = Double.random(in: -0.2...1.2)
            if let target = target {
                let left = Double(first.minY) + from * Double(first.height)
                let right = left + (target.y - left) * Double(last.maxX - first.minX) / (target.x - Double(first.minX))
                to = (right - Double(last.minY)) / Double(last.height)
                if to < -0.2 || to > 1.2 { continue }
            }
            // A flat line through the middle is the dullest, so leave those out.
            if target == nil, abs(from - to) < 0.25, abs(from + to - 1) < 0.5 { continue }
            // On a single screen, most of the line has to be in view.
            let isIn = (0...20).filter { (0...1).contains(from + (to - from) * Double($0) / 20) }.count
            if frames.count == 1, isIn < 13 { continue }
            let left = Double(first.minY) + from * Double(first.height), right = Double(last.minY) + to * Double(last.height)
            let tilt = (right - left) / Double(last.maxX - first.minX)
            // It has to be in view where it passes from one screen to the next.
            let isSeen = frames.allSatisfy { frame in
                [frame.minX, frame.maxX].allSatisfy { x in
                    guard x > first.minX, x < last.maxX else { return true }
                    let up = (left + tilt * Double(x - first.minX) - Double(frame.minY)) / Double(frame.height)
                    return up > 0.1 && up < 0.9
                }
            }
            if isSeen { return (left, right) }
        }
        return nil
    }

    var length: Double { release + 4.7 }

    func clockRate(at age: Double) -> Double {
        1 - (1 - Self.slowest) * (smooth(age, from: 0.1, to: 0.8) - smooth(age, from: release, to: release + 1))
    }

    // The camera stops altogether while the bullet crosses. Otherwise its line would drift, by a
    // different amount on each screen.
    func flight(at age: Double) -> Double {
        (clockRate(at: age) - Self.slowest) / (1 - Self.slowest)
    }

    // The shot as one screen sees it.
    struct Sight {
        var shot: Shot
        let begun: Double
        let frame: CGRect
        private var view: CameraView?
        private var fallen = 0.0

        init(_ shot: Shot, begun: Double, frame: CGRect) {
            self.shot = shot
            self.begun = begun
            self.frame = frame
        }

        // The bullet's line is fixed in the world just before it comes into view.
        mutating func follow(_ camera: CameraView, fallen: Double, rainSpeed: Double, now: Double) {
            guard view == nil || now - begun < Shot.enters else { return }
            view = camera
            self.fallen = fallen - (now - begun) * Shot.slowest * rainSpeed
        }

        func uniforms(from camera: CameraView, viewSlope: Double, depth: Float, rainSpeed: Double, now: Double) -> ShotUniforms {
            guard let view = view else { return ShotUniforms() }
            let points = Double(frame.height) / 2 / viewSlope   // for a slope of 1 on this screen

            // Each camera leans and tilts its own way. Undoing that at both edges of the screen
            // makes the lines meet where one screen ends and the next begins.
            let turn = (simd_quatd(angle: Double(view.bank), axis: [0, 0, 1])
                * simd_quatd(angle: Double(view.pitch), axis: [1, 0, 0])).inverse
            func edge(_ x: Double) -> (slope: SIMD2<Double>, age: Double) {
                let y = shot.middle.y + shot.tilt * (x - shot.middle.x)
                let ray = turn.act([(x - Double(frame.midX)) / points, (y - Double(frame.midY)) / points, 1])
                return ([ray.x / ray.z, ray.y / ray.z], Shot.enters + (x - shot.start) / shot.speed)
            }
            let left = edge(Double(frame.minX)), right = edge(Double(frame.maxX))
            let speed = (right.slope.x - left.slope.x) / (right.age - left.age)
            let tilt = (right.slope.y - left.slope.y) / (right.slope.x - left.slope.x)
            return ShotUniforms(
                origin: SIMD2(Float(view.sideways - camera.sideways), Float(view.forward - camera.forward)) * depth,
                facing: [sin(view.yaw), cos(view.yaw)],
                start: Float(left.slope.x - speed * left.age),
                speed: Float(speed),
                height: Float(left.slope.y - tilt * left.slope.x),
                tilt: Float(tilt),
                away: Float(shot.away) * depth,
                size: Float(0.17 * shot.scale / points),
                gap: Float((0.075 + 0.105 * shot.pace) * shot.scale / points),
                force: Float(shot.force),
                release: Float(shot.release),
                age: Float(now - begun),
                fallen: Float(fallen),
                fallRate: Float(Shot.slowest * rainSpeed),
                isGold: shot.isGold ? 1 : 0,
                seed: shot.seed)
        }
    }
}
