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
    let middle: SIMD2<Double>
    let tilt: Double
    let scale: Double     // points for a slope of 1, on the smallest screen
    let pace: Double      // from 0 for a slow bullet to 1 for a fast one
    let release: Double
    let away = Double.random(in: 0.13...0.2)   // in view depths
    let seed = UInt32.random(in: 0..<100_000)

    // `viewSlope` is half the height of a view, one unit of distance away.
    init(across frames: [CGRect], viewSlope: Double) {
        let first = frames.min { $0.minX < $1.minX }!, last = frames.max { $0.maxX < $1.maxX }!
        let left = Double(first.minX), right = Double(last.maxX)
        let isShared = frames.count > 1
        scale = Double(frames.map(\.height).min()!) / 2 / viewSlope
        pace = Double.random(in: 0...1)
        let fliesRight = Bool.random()
        speed = scale * (0.5 + 1.1 * pace) * (isShared ? 1.5 : 1) * (fliesRight ? 1 : -1)
        let ends = Self.randomEnds(first, last, frames: frames)
        tilt = (ends.right - ends.left) / (right - left)
        middle = SIMD2((left + right) / 2, (ends.left + ends.right) / 2)
        start = fliesRight ? left - 0.08 * scale : right + 0.08 * scale
        release = Self.enters + (right - left + 0.38 * scale) / abs(speed)
    }

    // The heights at which the line meets the far left and far right. They can be a little above
    // or below the screen, so some bullets come in through the top or the bottom.
    private static func randomEnds(_ first: CGRect, _ last: CGRect, frames: [CGRect]) -> (left: Double, right: Double) {
        while true {
            let from = Double.random(in: -0.2...1.2), to = Double.random(in: -0.2...1.2)
            // A flat line through the middle is the dullest, so leave those out.
            if abs(from - to) < 0.25, abs(from + to - 1) < 0.5 { continue }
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
    }

    var length: Double { release + 4.7 }

    func clockRate(at age: Double) -> Double {
        1 - (1 - Self.slowest) * (smooth(age, from: 0.1, to: 0.8) - smooth(age, from: release, to: release + 1))
    }

    // The shot as one screen sees it.
    struct Sight {
        let shot: Shot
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
                force: Float(0.45 + 1.25 * shot.pace),
                release: Float(shot.release),
                age: Float(now - begun),
                fallen: Float(fallen),
                fallRate: Float(Shot.slowest * rainSpeed),
                seed: shot.seed)
        }
    }
}
