import Foundation
import Metal
import simd

// One column of a structure. Must match the StructureColumn struct in the shader.
// Places and heights are in column widths; places start from where the structure begins.
struct StructureColumn {
    var place: SIMD2<Float>   // to the right, and ahead
    var bottom: Float
    var top: Float
    var id: UInt32
    var style: Style

    enum Style: UInt32 {
        case plain = 0
        case edge = 1      // brighter, for corners and joints
        case tunnel = 2    // even, without the bright ends that outline a wall
    }
}

// One corner of the floor. Must match the FloorCorner struct in the shader.
struct FloorCorner {
    var place: MTLPackedFloat3
    var across: Float   // columns from the middle
    var along: Float    // rows from where the structure begins
}

// Rain that lines up into something to fly through. It is built around the camera's own path,
// so the camera always passes through the middle.
struct Structure {
    static let clearWidth = 42.0     // open rain is left out this far to each side of the path
    static let centreCount = 64      // points along the path, for the shader
    private static let margin = 4.0  // open rain also stops this far before and after

    let depth: Double                // the view depth it was built for, in column widths
    let length: Double               // from the first column to the last
    let forward: Double              // where it begins, in view depths
    let sideways: Double
    private(set) var columns: [StructureColumn] = []
    private(set) var hiding: [MTLPackedFloat3] = []   // triangles that hide whatever is behind the walls
    private(set) var floor: [FloorCorner] = []             // a strip of triangles along the path
    private(set) var centres: [Float] = []         // the path to the right, evenly spaced along the gap
    private let path: CameraPath
    private let start: Double                      // in seconds of normal-speed flight

    enum Kind: CaseIterable { case longBend, sBends, winding, hills, curvedTunnel, curvedGates, wandering, wanderingLevel }

    // Chooses the camera's detour first, then builds the structure around it.
    static func make(_ kind: Kind, flown: Double, depth: Double, path: inout CameraPath) -> Structure {
        let start = flown + CameraPath.secondsPerDepth * 1.05   // beyond what can be seen
        let seconds = CameraPath.secondsPerDepth / depth        // to fly one column width
        // The camera covers more columns a second when it can see further, so stretch the
        // structure to match. Otherwise it would turn too fast on large screens.
        let length = max(100, 0.9 * depth)
        let (sideways, height) = detour(for: kind, scale: length / 100)
        path.addDetour(from: start, length: length * seconds,
                       sideways: { sideways($0) * seconds }, height: { height($0) * seconds })

        var structure = Structure(start: start, depth: depth, length: length, path: path)
        switch kind {
        case .longBend, .sBends, .winding, .hills, .wandering, .wanderingLevel:
            structure.addCorridor(halfWidth: .random(in: 6...8), bottom: -6, rows: .random(in: 10...12))
        case .curvedTunnel:
            structure.addTunnel(radius: .random(in: 8...10))
        case .curvedGates:
            structure.addGates(spacing: .random(in: 9...12))
        }
        return structure
    }

    // How far the path moves to the right and up, in column widths, for progress from 0 to 1. Each one
    // fades in and out, so it joins the open flight without a jerk.
    private static func detour(for kind: Kind, scale: Double) -> (sideways: (Double) -> Double, height: (Double) -> Double) {
        let side = Bool.random() ? scale : -scale
        switch kind {
        case .longBend, .curvedGates:   // one long curve that hides its own end
            let size = side * .random(in: 40...50)
            return ({ size * smooth($0, from: 0, to: 1) }, { _ in 0 })
        case .sBends:
            let size = side * .random(in: 4.5...5.5)
            return ({ size * sin(3 * .pi * $0) * smooth($0, from: 0, to: 0.4) * (1 - smooth($0, from: 0.6, to: 1)) }, { _ in 0 })
        case .winding:
            let size = side * .random(in: 10...13)
            return ({ size * sin(2 * .pi * $0) * smooth($0, from: 0, to: 0.5) * (1 - smooth($0, from: 0.5, to: 1)) }, { _ in 0 })
        case .hills:
            let size = side * .random(in: 3...4)
            return ({ _ in 0 }, { size * sin(3 * .pi * $0) * smooth($0, from: 0, to: 0.4) * (1 - smooth($0, from: 0.6, to: 1)) })
        case .wanderingLevel:   // different bends every time, on a level road
            return (randomWave(steepest: scale * .random(in: 0.5...0.7)), { _ in 0 })
        case .wandering, .curvedTunnel:   // bends and hills together, different every time
            return (randomWave(steepest: scale * .random(in: 0.5...0.7)), randomWave(steepest: scale * .random(in: 0.2...0.35)))
        }
    }

    // Waves whose lengths never line up, so no two are alike. Scaled to a set steepness, in column
    // widths for each hundredth of the way, because the random sizes could add up to too much.
    private static func randomWave(steepest: Double) -> (Double) -> Double {
        let waves = [(size: 1.0, count: 0.7...1.2), (0.4, 1.6...2.2), (0.12, 2.8...3.4)].map { wave in
            (size: wave.size, rate: 2 * .pi * Double.random(in: wave.count), phase: Double.random(in: 0...(2 * .pi)))
        }
        func shape(_ progress: Double) -> Double {
            waves.reduce(0) { $0 + $1.size * sin($1.rate * progress + $1.phase) }
                * smooth(progress, from: 0, to: 0.45) * (1 - smooth(progress, from: 0.55, to: 1))
        }
        let steps = (0..<100).map { abs(shape(Double($0 + 1) / 100) - shape(Double($0) / 100)) }
        let size = steepest / max(steps.max() ?? 0, 0.001)
        return { size * shape($0) }
    }

    private init(start: Double, depth: Double, length: Double, path: CameraPath) {
        self.start = start
        self.depth = depth
        self.length = length
        self.path = path
        forward = start / CameraPath.secondsPerDepth
        sideways = path.sideways(at: start) / CameraPath.secondsPerDepth
        let step = (length + 2 * Self.margin) / Double(Self.centreCount - 1)
        centres = (0..<Self.centreCount).map { Float(centre(at: Double($0) * step - Self.margin)) }
    }

    // How far ahead of the camera open rain is left out, in column widths.
    func gap(from camera: CameraView) -> SIMD2<Float> {
        let begins = (forward - camera.forward) * depth
        return SIMD2(Float(begins - Self.margin), Float(begins + length + Self.margin))
    }

    func origin(from camera: CameraView) -> SIMD3<Float> {
        SIMD3(Float((sideways - camera.sideways) * depth), Float(-camera.height * depth), Float((forward - camera.forward) * depth))
    }

    // The path, in column widths to the right of where the structure begins.
    private func centre(at ahead: Double) -> Double {
        let seconds = CameraPath.secondsPerDepth / depth
        return path.sideways(at: start + ahead * seconds) / seconds - sideways * depth
    }

    private func height(at ahead: Double) -> Double {
        let seconds = CameraPath.secondsPerDepth / depth
        return path.height(at: start + ahead * seconds) / seconds
    }

    // The place this far to the right of the path, measured square to the direction of flight.
    private func beside(_ ahead: Double, _ across: Double) -> SIMD2<Double> {
        let slope = centre(at: ahead + 0.5) - centre(at: ahead - 0.5)
        let stretch = (1 + slope * slope).squareRoot()
        return SIMD2(centre(at: ahead) + across / stretch, ahead - across * slope / stretch)
    }

    // Places are to the right and ahead. Heights are from the path at that point.
    private mutating func addColumn(_ ahead: Double, _ across: Double, bottom: Double, rows: Int, style: StructureColumn.Style = .plain) {
        let low = height(at: ahead) + bottom
        columns.append(StructureColumn(
            place: SIMD2<Float>(beside(ahead, across)), bottom: Float(low), top: Float(low + Double(rows) * glyphAspect),
            id: .random(in: 0...(.max)), style: style))
    }

    private func corner(_ ahead: Double, _ across: Double, _ up: Double) -> MTLPackedFloat3 {
        let place = beside(ahead, across)
        return MTLPackedFloat3Make(Float(place.x), Float(height(at: ahead) + up), Float(place.y))
    }

    // Four corners, in order around the edge.
    private mutating func hide(_ corners: MTLPackedFloat3...) {
        hiding += [0, 1, 2, 0, 2, 3].map { corners[$0] }
    }

    // Characters lying flat, with a surface just below that hides the rain under them.
    private mutating func addFloor(halfWidth: Double, at up: Double) {
        let edge = halfWidth + 1   // past the walls, so nothing shows through where they meet
        var along = 0.0
        for step in 0...Int(length) {
            let ahead = Double(step), next = ahead + 1
            for across in [-halfWidth, halfWidth] {
                floor.append(FloorCorner(place: corner(ahead, across, up), across: Float(across), along: Float(along / glyphAspect)))
            }
            along += simd_length(SIMD3(centre(at: next) - centre(at: ahead), height(at: next) - height(at: ahead), 1))
            guard next <= length else { break }
            hide(corner(ahead, -edge, up - 0.4), corner(ahead, edge, up - 0.4),
                 corner(next, edge, up - 0.4), corner(next, -edge, up - 0.4))
        }
    }

    // Walls on both sides of the path, a floor, and a front that hides the empty space outside them.
    private mutating func addCorridor(halfWidth: Double, bottom: Double, rows: Int) {
        let top = bottom + Double(rows) * glyphAspect
        addFloor(halfWidth: halfWidth, at: bottom)
        for side in [-1.0, 1.0] {
            let behind = side * (halfWidth + 0.4)   // so the surface does not hide the characters on it
            var ahead = 0.0, count = 0
            while ahead <= length {
                addColumn(ahead, side * halfWidth, bottom: bottom, rows: rows, style: count % 11 == 0 ? .edge : .plain)
                // Steps along the wall, not along the flight, keep the columns evenly spaced.
                let half = beside(ahead + 0.5, side * halfWidth) - beside(ahead, side * halfWidth)
                let next = ahead + 0.5 / max(simd_length(half), 0.25)
                if next <= length {
                    hide(corner(ahead, behind, bottom), corner(next, behind, bottom), corner(next, behind, top), corner(ahead, behind, top))
                }
                ahead = next
                count += 1
            }

            for across in stride(from: halfWidth + 1, to: Self.clearWidth, by: 1) {
                addColumn(0, side * across, bottom: bottom, rows: rows)
            }
            let end = side * Self.clearWidth
            hide(corner(0.4, behind, bottom), corner(0.4, end, bottom), corner(0.4, end, top), corner(0.4, behind, top))
        }
    }

    // Rings around the path, with a skin outside them so far rings do not show through near ones.
    private mutating func addTunnel(radius: Int) {
        let size = Double(radius), spacing = 3.0
        func rise(_ across: Double) -> Double { max(size * size - across * across, 0).squareRoot() }

        for ahead in stride(from: 0, through: length, by: spacing) {
            for across in -radius...radius {
                let high = rise(Double(across)), low = rise(Double(abs(across)) + 1)
                let rows = max(Int(((high - low) / glyphAspect).rounded()), 1)
                let bottom = high - Double(rows) * glyphAspect
                addColumn(ahead, Double(across), bottom: bottom, rows: rows, style: .tunnel)
                addColumn(ahead, Double(across), bottom: -high, rows: rows, style: .tunnel)
            }

            let next = ahead + spacing, sides = 28
            guard next <= length else { break }
            func skin(_ ahead: Double, _ side: Int) -> MTLPackedFloat3 {
                let angle = 2 * Double.pi * Double(side) / Double(sides)
                return corner(ahead, cos(angle) * (size + 1.2), sin(angle) * (size + 1.2))
            }
            for side in 0..<sides {
                hide(skin(ahead, side), skin(next, side), skin(next, side + 1), skin(ahead, side + 1))
            }
        }
    }

    // A line of doorways that follow the path, so each one comes into view a little late.
    private mutating func addGates(spacing: Double) {
        let door = 6, wide = 15, bottom = -8.0, rows = 16, beam = 3
        let top = bottom + Double(rows) * glyphAspect, beamBottom = top - Double(beam) * glyphAspect
        addFloor(halfWidth: Double(wide), at: bottom)
        for ahead in stride(from: 0, through: length, by: spacing) {
            for across in -wide...wide {
                let isDoor = abs(across) < door
                addColumn(ahead, Double(across), bottom: isDoor ? beamBottom : bottom, rows: isDoor ? beam : rows,
                          style: abs(across) == door ? .edge : .plain)
            }
            for (left, right, low) in [(-wide, -door, bottom), (door, wide, bottom), (-door, door, beamBottom)] {
                let back = ahead + 0.4, left = Double(left), right = Double(right)
                hide(corner(back, left, low), corner(back, right, low), corner(back, right, top), corner(back, left, top))
            }
        }
    }
}
