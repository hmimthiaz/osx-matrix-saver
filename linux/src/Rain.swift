import Foundation

// One lit stretch of a column: a drop with its trail. Laid out like the inputs of the rain's vertex shader.
struct RainStretch {
    var place: SIMD2<Float>      // across and ahead, from the camera
    var rows: SIMD2<Float>       // from the leading end to the far end of the trail, cut to what is in view
    var trail: SIMD2<Float>      // for each of the column's two drops: trail length,
    var front: SIMD2<Int32>      // leading row,
    var cycle: SIMD2<Int32>      // and rows between repeats
    var light: Float
    var gold: Float              // 0 for the rain colour, 1 for gold
    var id: UInt32
    var drop: UInt32             // which of the two drops this is
}

struct RainColumn {
    var place: SIMD2<Float>      // across and ahead, from the camera
    var id: UInt32
}

// What the rain needs to know about the view. Distances are in column widths.
struct RainView {
    var camera: [Float]                         // the matrix, column by column
    var facing: SIMD2<Float>                    // sine and cosine of the camera's yaw
    var depth: Float                            // how far the camera can see
    var halfWidth: Float                        // columns stand this far to each side of the view
    var sideways: Float                         // how far the camera has drifted to the right
    var rise: Float                             // moves the rain as the camera climbs
    var forward: Double                         // how many times the camera has flown the full depth
    var fallen: Float                           // how long the rain has been falling
    var gap: SIMD2<Float>                       // open rain is left out between these distances ahead,
    var clearWidth: Float                       // this far to each side of the path
    var centre: Float
    var takeover: SIMD4<Float>                  // Smith's reach: centre (across and ahead), radius, strength
    var centres: [Float]                        // the path to the right of `centre`, evenly spaced along the gap
}

// Works out where the rain is. The processor does this, as only a few of the many stretches are in view
// and a small graphics chip is slow to throw the rest away. It follows src/Shader.swift.
struct Rain {
    let seed: UInt32

    func stretches(in view: RainView) -> [RainStretch] {
        var found: [RainStretch] = []
        found.reserveCapacity(4096)
        forEachColumn(in: view) { add($0, view: view, to: &found) }
        return found
    }

    // The columns with debris that can be in view now. The graphics chip checks every row of these, so
    // this leaves out those that the bullet has not reached, those whose debris is gone, and those too
    // far to the side. `edge` is the slope to the side of the view. Follows findHit in the shaders.
    func struckColumns(in view: RainView, by shot: ShotUniforms, debrisClock: (Float) -> Float, edge: Float) -> [RainColumn] {
        var found: [RainColumn] = []
        let aside = shot.gap * abs(shot.tilt), now = debrisClock(shot.age)
        let furthest = edge + 1.5 * shot.force + 0.5   // more than anything is thrown
        forEachColumn(in: view) { column in
            let from = column.place - shot.origin
            let ahead = from.x * shot.facing.x + from.y * shot.facing.y
            guard ahead >= 1 else { return }
            let across = (from.x * shot.facing.y - from.y * shot.facing.x) / ahead
            let middle = (across - shot.start) / shot.speed, spread = aside / abs(shot.speed)
            guard shot.age > middle - spread, abs(across) < furthest,
                  now - debrisClock(middle + spread + 1.6 * shot.gap) < 2.8 else { return }
            found.append(column)
        }
        return found
    }

    private func forEachColumn(in view: RainView, _ use: (RainColumn) -> Void) {
        let count = UInt32(view.halfWidth * 5)
        let lap = view.forward.rounded(.down), travel = Float(view.forward - lap)
        let thisLap = UInt32(truncatingIfNeeded: Int(lap))
        for index in 0..<count {
            if let column = findColumn(index, of: count, lap: thisLap, travel: travel, view: view) { use(column) }
        }
    }

    private func findColumn(_ index: UInt32, of count: UInt32, lap: UInt32, travel: Float, view: RainView) -> RainColumn? {
        // Once the camera passes a column, it returns in the distance with a new id.
        var along = (Float(index) + share(index, seed, 1)) / Float(count) - travel
        var lap = lap
        if along < 0 {
            along += 1
            lap &+= 1
        }
        let id = hash(index, lap, seed)
        let place = Float(Int32(bitPattern: lap)) + (Float(index) + 0.5) / Float(count)
        guard share(id, seed, 6) < density(at: place) else { return nil }

        // Golden ratio steps spread the columns evenly; the hash hides the pattern.
        let ahead = along * view.depth, middle = ahead * view.facing.x / view.facing.y   // the middle of the view here
        var across = fraction(Float(index &* 0x9E3779B9) / 4294967296 + 0.05 * share(id, seed, 2) + share(lap, seed, 3))
        across = fraction(across - (view.sideways + middle) / (2 * view.halfWidth))
        return RainColumn(place: SIMD2((across * 2 - 1) * view.halfWidth + middle, ahead), id: id)
    }

    private func add(_ column: RainColumn, view: RainView, to found: inout [RainStretch]) {
        // Fade in from the distance, and fade out before a column fills the screen.
        let id = column.id, spot = column.place, along = spot.y / view.depth
        let isAgent = share(id, seed, 8) < 0.033
        let light = min((isAgent ? 2.2 : 1.5) * pow(max(1 - along, 0), 1.3), 1) * step(along, from: 0.03, to: 0.10)
        guard light > 0 else { return }
        guard !isCleared(spot, view), let heights = visibleHeights(at: spot, view) else { return }

        // Columns within Smith's reach turn gold, each at a slightly different moment.
        let from = spot - SIMD2(view.takeover.x, view.takeover.y)
        let away = (from.x * from.x + from.y * from.y).squareRoot() * (0.75 + 0.5 * share(id, seed, 9))
        let taken = 1 - step(away / max(view.takeover.z, 0.001), from: 0.8, to: 1)
        let gold = isAgent ? 1 : taken * view.takeover.w

        // The rows in view, and one more at each end for the corners of a leaning column.
        let aspect = Float(glyphAspect)
        let first = 2047 - (heights.top - view.rise) / aspect, last = 2049 - (heights.bottom - view.rise) / aspect
        var trail = SIMD2<Float>(), front = SIMD2<Int32>(), cycle = SIMD2<Int32>()
        for i in 0..<2 {
            let k = seed + UInt32(i) * 101
            trail[i] = mix(10, 34, share(id, k, 2))
            cycle[i] = Int32(mix(60, 120, share(id, k, 3)))
            front[i] = Int32(view.fallen * mix(5, 17, share(id, k, 1)) + share(id, k, 4) * Float(cycle[i]))
        }
        for i in 0..<2 {
            // From the lowest repeat of this drop that is in view, upwards.
            let rows = Int32(trail[i].rounded(.up))
            let above = ((Float(front[i] - rows + 1) - last) / Float(cycle[i])).rounded(.down)
            var leading = front[i] - cycle[i] * (Int32(above) + 1)
            while Float(leading + 1) > first {
                found.append(RainStretch(
                    place: spot, rows: SIMD2(min(Float(leading + 1), last), max(Float(leading - rows + 1), first)),
                    trail: trail, front: front, cycle: cycle, light: light, gold: gold,
                    id: id, drop: UInt32(i)))
                leading -= cycle[i]
            }
        }
    }

    // The share of columns present at a place along the flight, from 0.3 to 1. It depends on the
    // place and not the time, so a column never appears or vanishes in view.
    private func density(at place: Float) -> Float {
        let broad = sin(6.2832 * (place / 3.7 + share(seed, 4, 0))), narrow = sin(6.2832 * (place / 0.9 + share(seed, 5, 0)))
        let wave = 0.5 + 0.31 * broad + 0.19 * narrow
        return 0.3 + 0.7 * wave * wave
    }

    // Whether a place is inside a corridor. This also depends on the place and not the time.
    private func isCleared(_ place: SIMD2<Float>, _ view: RainView) -> Bool {
        guard place.y > view.gap.x, place.y < view.gap.y, view.centres.count > 1 else { return false }
        let at = (place.y - view.gap.x) / (view.gap.y - view.gap.x) * Float(view.centres.count - 1)
        let i = min(Int(at), view.centres.count - 2)
        return abs(place.x - view.centre - mix(view.centres[i], view.centres[i + 1], at - Float(i))) < view.clearWidth
    }

    // The part of an upright line at this place that is in view.
    private func visibleHeights(at place: SIMD2<Float>, _ view: RainView) -> (bottom: Float, top: Float)? {
        let m = view.camera
        func row(_ i: Int) -> (middle: Float, up: Float) { (m[i] * place.x + m[8 + i] * place.y + m[12 + i], m[4 + i]) }
        let x = row(0), y = row(1), w = row(3)
        let bottom = (-w.middle - y.middle) / (y.up + w.up), top = (w.middle - y.middle) / (y.up - w.up)
        let low = (x: x.middle + x.up * bottom, w: w.middle + w.up * bottom)
        let high = (x: x.middle + x.up * top, w: w.middle + w.up * top)
        let margin = 0.5 * (m[0] * m[0] + m[4] * m[4] + m[8] * m[8]).squareRoot()
        let isLeft = low.x < -low.w - margin && high.x < -high.w - margin
        let isRight = low.x > low.w + margin && high.x > high.w + margin
        return isLeft || isRight || max(low.w, high.w) <= 0 || bottom >= top ? nil : (bottom, top)
    }
}

// Must match hashInt in the shaders.
private func hash(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> UInt32 {
    var h = a &* 0x9E3779B1 ^ b &* 0x85EBCA77 ^ c &* 0xC2B2AE3D
    h ^= h >> 15; h = h &* 0x2C1B3C6D
    h ^= h >> 12; h = h &* 0x297A2D39
    h ^= h >> 15
    return h
}

private func share(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> Float { Float(hash(a, b, c) >> 8) / 16777216 }
private func fraction(_ x: Float) -> Float { x - x.rounded(.down) }
private func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

private func step(_ value: Float, from start: Float, to end: Float) -> Float {
    let x = min(max((value - start) / (end - start), 0), 1)
    return x * x * (3 - 2 * x)
}
