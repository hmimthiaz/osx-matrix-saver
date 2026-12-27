import Foundation
import simd

// Three numbers with no padding, laid out like packed_float3 in the shader.
struct PackedFloat3 {
    var x, y, z: Float

    init(_ x: Float, _ y: Float, _ z: Float) {
        (self.x, self.y, self.z) = (x, y, z)
    }
}

// One column of a structure. Must match the StructureColumn struct in the shader.
// Places and heights are in column widths; places start from where the structure begins.
struct StructureColumn {
    var place: SIMD2<Float>   // to the right, and ahead
    var bottom: Float
    var top: Float
    var id: UInt32
    var style: UInt32         // kept whole, as an enum would fill only one of its four bytes

    init(place: SIMD2<Float>, bottom: Float, top: Float, id: UInt32, style: Style) {
        self.place = place
        self.bottom = bottom
        self.top = top
        self.id = id
        self.style = style.rawValue
    }

    enum Style: UInt32 {
        case plain = 0
        case edge = 1      // brighter, for corners and joints
        case tunnel = 2    // even, without the bright ends that outline a wall
    }
}

// One corner of the floor. Must match the FloorCorner struct in the shader.
struct FloorCorner {
    var place: PackedFloat3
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
    private(set) var hiding: [PackedFloat3] = []   // triangles that hide whatever is behind the walls
    private(set) var floor: [FloorCorner] = []             // a strip of triangles along the path
    private(set) var centres: [Float] = []         // the path to the right, evenly spaced along the gap
    private let path: CameraPath
    private let start: Double                      // in seconds of normal-speed flight

    enum Kind: CaseIterable {
        case longBend, sBends, winding, hills, curvedTunnel, curvedGates, wandering, wanderingLevel, street

        // Never the same kind twice in a row. Half the time a corridor leads to a street, which
        // makes about one in three a street.
        static func random(after last: Kind?) -> Kind? {
            if last != .street, Bool.random() { return .street }
            return allCases.filter { $0 != last && $0 != .street }.randomElement()
        }
    }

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
        case .street:
            structure.addStreet()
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
        case .street:   // gentler, so buildings on the inside of a bend have room
            return (randomWave(steepest: scale * .random(in: 0.3...0.5)), { _ in 0 })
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

    private func corner(_ ahead: Double, _ across: Double, _ up: Double) -> PackedFloat3 {
        let place = beside(ahead, across)
        return PackedFloat3(Float(place.x), Float(height(at: ahead) + up), Float(place.y))
    }

    // Four corners, in order around the edge.
    private mutating func hide(_ corners: PackedFloat3...) {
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
            func skin(_ ahead: Double, _ side: Int) -> PackedFloat3 {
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

    // MARK: - Streets

    // Ground for one building, turned to face along the street. Buildings keep straight walls, even
    // on a bend.
    private struct Plot {
        let middle: SIMD2<Double>
        let right: SIMD2<Double>
        let ahead: SIMD2<Double>

        func place(_ across: Double, _ along: Double) -> SIMD2<Double> {
            middle + right * across + ahead * along
        }
    }

    private func plot(at ahead: Double) -> Plot {
        let slope = centre(at: ahead + 0.5) - centre(at: ahead - 0.5)
        let stretch = (1 + slope * slope).squareRoot()
        return Plot(middle: SIMD2(centre(at: ahead), ahead),
                    right: SIMD2(1, -slope) / stretch, ahead: SIMD2(slope, 1) / stretch)
    }

    private mutating func addColumn(at place: SIMD2<Double>, bottom: Double, rows: Int, style: StructureColumn.Style) {
        columns.append(StructureColumn(
            place: SIMD2<Float>(place), bottom: Float(bottom), top: Float(bottom + Double(rows) * glyphAspect),
            id: .random(in: 0...(.max)), style: style))
    }

    // One straight wall, with the surface behind it moved `inset` towards the inside of the building.
    private mutating func addWall(from a: SIMD2<Double>, to b: SIMD2<Double>, inset: SIMD2<Double>, bottom: Double, rows: Int) {
        let count = max(Int(simd_length(b - a).rounded()), 1)
        for step in 0...count {
            addColumn(at: a + (b - a) * Double(step) / Double(count), bottom: bottom, rows: rows,
                      style: step == 0 || step == count ? .edge : .plain)
        }
        hideWall(from: a + inset, to: b + inset, bottom: bottom, rows: rows)
    }

    private mutating func hideWall(from a: SIMD2<Double>, to b: SIMD2<Double>, bottom: Double, rows: Int) {
        let top = bottom + Double(rows) * glyphAspect
        func point(_ place: SIMD2<Double>, _ up: Double) -> PackedFloat3 {
            PackedFloat3(Float(place.x), Float(up), Float(place.y))
        }
        hide(point(a, bottom), point(b, bottom), point(b, top), point(a, top))
    }

    // The front and both sides. The back is never seen, as the camera only flies forwards.
    private mutating func addBox(_ plot: Plot, across: ClosedRange<Double>, along: ClosedRange<Double>, bottom: Double, rows: Int) {
        let left = across.lowerBound, right = across.upperBound, front = along.lowerBound, back = along.upperBound
        addWall(from: plot.place(left, front), to: plot.place(right, front), inset: plot.ahead * 0.4, bottom: bottom, rows: rows)
        addWall(from: plot.place(left, front), to: plot.place(left, back), inset: plot.right * 0.4, bottom: bottom, rows: rows)
        addWall(from: plot.place(right, front), to: plot.place(right, back), inset: plot.right * -0.4, bottom: bottom, rows: rows)
    }

    private mutating func addRoundTower(_ plot: Plot, across: Double, radius: Double, bottom: Double, rows: Int) {
        let count = Int((2 * .pi * radius).rounded()), sides = 16
        func edge(_ turn: Double, _ size: Double) -> SIMD2<Double> {
            plot.place(across + cos(2 * .pi * turn) * size, sin(2 * .pi * turn) * size)
        }
        for step in 0..<count {
            addColumn(at: edge(Double(step) / Double(count), radius), bottom: bottom, rows: rows, style: step % 6 == 0 ? .edge : .plain)
        }
        for side in 0..<sides {
            hideWall(from: edge(Double(side) / Double(sides), radius - 0.5), to: edge(Double(side + 1) / Double(sides), radius - 0.5),
                     bottom: bottom, rows: rows)
        }
    }

    // A building of a random kind. `across` is its side nearest the street.
    private mutating func addBuilding(_ plot: Plot, side: Double, across: Double, width: Double, depth: Double, ground: Double, rows: Int) {
        // `inset` makes each storey block smaller than the one below.
        func block(_ inset: Double) -> (across: ClosedRange<Double>, along: ClosedRange<Double>) {
            let near = side * (across + inset), far = side * (across + width - inset)
            return (min(near, far)...max(near, far), (inset - depth / 2)...(depth / 2 - inset))
        }
        let whole = block(0)
        switch Int.random(in: 0..<10) {
        case 0..<2 where rows >= 12:   // stepped
            let steps = Int.random(in: 2...4), inset = min(width, depth) / 2 / Double(steps + 1)
            var bottom = ground
            for step in 0..<steps {
                let part = block(inset * Double(step)), tall = rows / steps
                addBox(plot, across: part.across, along: part.along, bottom: bottom, rows: tall)
                bottom += Double(tall) * glyphAspect
            }
        case 2..<4:   // round
            let radius = min(width, depth) / 2
            addRoundTower(plot, across: side * (across + radius), radius: radius, bottom: ground, rows: rows)
        case 4..<6:   // with a mast
            addBox(plot, across: whole.across, along: whole.along, bottom: ground, rows: rows)
            let mast = block(min(width, depth) / 2 - 1)
            addBox(plot, across: mast.across, along: mast.along, bottom: ground + Double(rows) * glyphAspect, rows: .random(in: 5...12))
        default:
            addBox(plot, across: whole.across, along: whole.along, bottom: ground, rows: rows)
        }
    }

    // Something overhead, from one side of the street to the other.
    private mutating func addCrossing(_ plot: Plot, halfWidth: Double, depth: Double, bottom: Double, rows: Int) {
        let along = -depth / 2, wall = plot.ahead * 0.4
        addWall(from: plot.place(-halfWidth, along), to: plot.place(halfWidth, along), inset: wall, bottom: bottom, rows: rows)
        // Its underside, which the camera passes below.
        let corners = [(-halfWidth, along + 0.4), (halfWidth, along + 0.4), (halfWidth, -along), (-halfWidth, -along)].map {
            plot.place($0.0, $0.1)
        }.map { PackedFloat3(Float($0.x), Float(bottom), Float($0.y)) }
        hide(corners[0], corners[1], corners[2], corners[3])
    }

    // A street that is different every time: its bends, width, skyline, buildings and crossings.
    private mutating func addStreet() {
        let ground = -6.0, road = Double.random(in: 8.5...11)
        let skyline = Double.random(in: 10...24), variety = Double.random(in: 0.3...0.8), gaps = Double.random(in: 1...6)
        addFloor(halfWidth: road + 2, at: ground)

        for side in [-1.0, 1.0] {
            for isBehind in [false, true] {   // a second, taller row shows above and between the first
                var ahead = isBehind ? Double.random(in: 4...14) : Double.random(in: 0...4)
                while true {
                    let depth = Double.random(in: 7...16), width = Double.random(in: 7...12)
                    guard ahead + depth <= length else { break }
                    let height = (isBehind ? 1.6 : 1) * skyline * Double.random(in: (1 - variety)...(1 + variety))
                    let across = isBehind ? road + .random(in: 16...20) : road + .random(in: 0.5...3)
                    addBuilding(plot(at: ahead + depth / 2), side: side, across: across, width: width, depth: depth,
                                ground: ground, rows: max(Int(height), 8))
                    ahead += depth + gaps * .random(in: 0.5...1.5) + (isBehind ? 5 : 0)
                }
            }
        }

        // Up to four footbridges or archways, spread out so they never crowd each other.
        let crossings = Int.random(in: 0...4)
        for crossing in 0..<crossings {
            let ahead = length * (Double(crossing) + .random(in: 0.3...0.8)) / Double(crossings)
            let plot = plot(at: ahead)
            if Bool.random() {
                addCrossing(plot, halfWidth: road + 4, depth: 3, bottom: .random(in: 7...14), rows: .random(in: 2...3))
            } else {
                let depth = Double.random(in: 6...10), bottom = Double.random(in: 7...11), rows = Int.random(in: 6...14)
                let legRows = Int(((bottom - ground) / glyphAspect).rounded()) + rows
                addCrossing(plot, halfWidth: road, depth: depth, bottom: ground + Double(legRows - rows) * glyphAspect, rows: rows)
                for side in [-1.0, 1.0] {
                    addBox(plot, across: min(side * road, side * (road + 9))...max(side * road, side * (road + 9)),
                           along: (-depth / 2)...(depth / 2), bottom: ground, rows: legRows)
                }
            }
        }
    }
}
