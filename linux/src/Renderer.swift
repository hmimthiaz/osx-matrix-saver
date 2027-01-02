import CSystem
import Foundation
import simd

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// A pair of shaders, with the places of their settings.
private final class Program {
    private let id: GLuint
    private var places: [String: GLint] = [:]

    init(_ vertex: String, _ fragment: String) throws { id = try Renderer.link(vertex, fragment) }

    func use() { glUseProgram(id) }

    // OpenGL ignores a setting that this pair does not have.
    func place(_ name: String) -> GLint {
        if let known = places[name] { return known }
        let place = glGetUniformLocation(id, name)
        places[name] = place
        return place
    }
}

// A corridor, with its parts copied to where the graphics chip can read them.
private final class BuiltStructure {
    let structure: Structure
    let walls: GLuint, hiding: GLuint, floor: GLuint
    private var buffers: [GLuint] = []

    init(_ structure: Structure) {
        self.structure = structure
        var arrays = [GLuint](repeating: 0, count: 3)
        glGenVertexArrays(3, &arrays)
        (walls, hiding, floor) = (arrays[0], arrays[1], arrays[2])
        buffers = [GLuint](repeating: 0, count: 3)
        glGenBuffers(3, &buffers)

        fill(walls, buffers[0], structure.columns)
        let column = GLsizei(MemoryLayout<StructureColumn>.stride)
        for (slot, offset) in [(GLuint(0), 0), (1, 8)] {
            glVertexAttribPointer(slot, 2, GLenum(GL_FLOAT), GLboolean(GL_FALSE), column, UnsafeRawPointer(bitPattern: offset))
        }
        glVertexAttribIPointer(2, 2, GLenum(GL_UNSIGNED_INT), column, UnsafeRawPointer(bitPattern: 16))
        for slot in 0..<GLuint(3) {
            glEnableVertexAttribArray(slot)
            glVertexAttribDivisor(slot, 1)   // one for each column, not each corner
        }

        fill(hiding, buffers[1], structure.hiding)
        glVertexAttribPointer(0, 3, GLenum(GL_FLOAT), GLboolean(GL_FALSE), GLsizei(MemoryLayout<PackedFloat3>.stride), nil)
        glEnableVertexAttribArray(0)

        fill(floor, buffers[2], structure.floor)
        let corner = GLsizei(MemoryLayout<FloorCorner>.stride)
        glVertexAttribPointer(0, 3, GLenum(GL_FLOAT), GLboolean(GL_FALSE), corner, nil)
        glVertexAttribPointer(1, 2, GLenum(GL_FLOAT), GLboolean(GL_FALSE), corner, UnsafeRawPointer(bitPattern: 12))
        glEnableVertexAttribArray(0)
        glEnableVertexAttribArray(1)
        glBindVertexArray(0)
    }

    deinit {
        glDeleteBuffers(GLsizei(buffers.count), buffers)
        glDeleteVertexArrays(3, [walls, hiding, floor])
    }

    private func fill<T>(_ array: GLuint, _ buffer: GLuint, _ items: [T]) {
        glBindVertexArray(array)
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), buffer)
        items.withUnsafeBytes { glBufferData(GLenum(GL_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, GLenum(GL_STATIC_DRAW)) }
    }
}

// Something to check on its own.
enum Scene {
    case corridor(Structure.Kind), clock, message, box, ball, duel, explosions
    case bullet, bulletBox, bulletBall, bulletClock, bullets   // the last one is a mixture

    static let all: [(name: String, scene: Scene)] = Structure.Kind.allCases.map { ("\($0)", .corridor($0)) }
        + [("clock", .clock), ("message", .message), ("box", .box), ("ball", .ball), ("duel", .duel), ("explosions", .explosions), ("bullet", .bullet), ("bulletBox", .bulletBox),
           ("bulletBall", .bulletBall), ("bulletClock", .bulletClock), ("bullets", .bullets)]

    var hasBullets: Bool {
        switch self {
        case .bullet, .bulletBox, .bulletBall, .bulletClock, .bullets: return true
        default: return false
        }
    }
}

// Flies through the rain and draws it into the current OpenGL ES context, which needs a depth buffer.
final class Renderer {
    private static let viewSlope = 0.577   // half the screen height per unit of distance: 60 degrees

    var settings: Settings {
        didSet {
            // Show some soon after the choice changes, so its effect can be seen.
            if settings.surprises != oldValue.surprises {
                nextSurprise = time + 1
                nextShow = now + 10
                nextShot = now + 20
                quietUntil = 0
                nextStructure = time + 1
            }
            if settings.surprises == .off {
                surprises = []
                show = nil
                bulletTime = nil
                takeover = nil
                built = nil
                sight = nil
                targetAppeared = nil
            }
        }
    }
    var isSmall = false                       // the preview in the options
    var takeAnnouncement: () -> String? = { nil }   // a new version to tell people about
    private static let slowestForStructures = 0.3
    private let rain, walls, floor, hiding, screen, surprise, debris, bullet: Program
    private let onScreen: (array: GLuint, buffer: GLuint)    // the clock or a message, filled again for each frame
    private let unfilled: GLuint                             // for characters that the graphics chip places by itself
    private let struckColumns: (array: GLuint, buffer: GLuint)   // columns a bullet could hit, filled for each frame
    private let stretches: (array: GLuint, buffer: GLuint)   // the rain in view, filled again for each frame
    private var path = CameraPath()
    private let places = Rain(seed: .random(in: 0..<100_000))
    private var progress = Progress()
    private var time = 0.0             // slows down in bullet time and for a bullet, and waits while a message is typed
    private var now = 0.0              // does neither
    private var quietUntil = 0.0       // only plain rain until then, so that things do not pile up
    private var built: BuiltStructure?
    private var nextStructure: Double
    private var lastStructure: Structure.Kind?
    private let only: Scene?
    private var show: (begun: Double, act: Show)?
    private var nextShow = Double.random(in: 15...35)
    private var surprises: [Surprise] = []
    private var nextSurprise = Double.random(in: 8...25)
    private var bulletTime: BulletTime?
    private var takeover: Takeover?
    private var sight: Shot.Sight?            // a bullet crossing the view
    private var camera: CameraView?
    private var nextShot: Double
    private var targetAppeared: Double?       // when something appeared for the next bullet to hit
    private static let targetTime = 2.6       // how long before the bullet it appears
    private var ran = 0.0                     // seconds since the start, pauses included
    private var reach = SIMD2<Double>.zero    // half the width and height of the view, one unit of distance away
    private var frame = CGRect.zero
    var desktopFrame: CGRect?                 // its place among the other screens, if it covers one
    var others: [Unowned] = []                // the other screens

    // Seconds since the clock or the message began, or since the explosion or the shot.
    var age: Double? {
        if only?.hasBullets == true { return shotAge }
        return show.map { now - $0.begun } ?? surprises.first.map { time - $0.born - $0.fuse }
    }

    // How far the camera is past the start of the corridor, in column widths, and how long that is.
    private(set) var corridor: (passed: Double, length: Double)?

    // The first corridor starts to form after this many seconds.
    init(settings: Settings, glyphs: URL, firstCorridor: Double, only: Scene? = nil) throws {
        self.settings = settings
        if only != nil {   // or there would be nothing to see
            self.settings.surprises = .sometimes
            self.settings.flySpeed = max(settings.flySpeed, Self.slowestForStructures)
        }
        self.only = only
        nextStructure = firstCorridor
        switch only {
        case nil: nextShot = .random(in: 120...300)   // sooner than later ones, as many runs are short
        case let scene?: nextShot = scene.hasBullets ? 2 : .infinity
        }
        rain = try Program(Shaders.rainVertex, Shaders.rainFragment)
        walls = try Program(Shaders.wallVertex, Shaders.wallFragment)
        floor = try Program(Shaders.floorVertex, Shaders.floorFragment)
        hiding = try Program(Shaders.hidingVertex, Shaders.hidingFragment)
        screen = try Program(Shaders.screenVertex, Shaders.screenFragment)
        surprise = try Program(Shaders.surpriseVertex, Shaders.surpriseFragment)
        debris = try Program(Shaders.debrisVertex, Shaders.surpriseFragment)
        bullet = try Program(Shaders.bulletVertex, Shaders.surpriseFragment)
        try Self.loadGlyphs(glyphs)

        var array: GLuint = 0
        glGenVertexArrays(1, &array)
        unfilled = array
        stretches = Self.makeStretches()
        onScreen = Self.makeOnScreen()
        struckColumns = Self.makeStruckColumns()
        // Light adds up, so everything can be drawn in any order without sorting.
        glEnable(GLenum(GL_BLEND))
        glBlendFunc(GLenum(GL_ONE), GLenum(GL_ONE))
    }

    // `scale` is the number of pixels per point.
    func draw(elapsed: Double, width: Int, height: Int, scale: Double) {
        let step = min(max(elapsed, 0), 0.25)   // after a pause, carry on from where we were
        now += step
        ran += elapsed
        time += step * (bulletTime?.clockRate(at: now) ?? 1) * (show.map { $0.act.clockRate(at: now - $0.begun) } ?? 1)
            * (sight.map { $0.shot.clockRate(at: now - $0.begun) } ?? 1)
        updateShow()
        // The usual drift in speed would rush the bends, so it stops a while before they begin.
        let isNear = built.map { $0.structure.forward - progress.flown / CameraPath.secondsPerDepth < 0.5 } ?? false
        progress.advance(to: time, along: path, settings: settings, isSteady: isNear,
                         flight: sight.map { $0.shot.flight(at: now - $0.begun) / $0.shot.clockRate(at: now - $0.begun) } ?? 1)
        let aspect = Double(width) / Double(height)
        let focal = Double(height) / 2 / Self.viewSlope
        let normalDistance = focal / (settings.cellWidth * (isSmall ? 0.43 : 1) * scale)   // where characters appear at their set size
        let depth = normalDistance * 3
        updateStructure(depth: depth)
        reach = SIMD2(Self.viewSlope * aspect, Self.viewSlope)
        frame = desktopFrame ?? CGRect(x: 0, y: 0, width: Double(width) / scale, height: Double(height) / scale)
        updateShot()
        updateSurprises()
        let pose = path.pose(at: time, distance: progress.flown, flySpeed: settings.flySpeed)
        let view = CameraView(pose: pose, flown: progress.flown, bulletTime: bulletTime, now: now)
        camera = view
        sight?.follow(view, fallen: progress.fallen, rainSpeed: settings.rainSpeed, now: now)
        let shot = sight?.uniforms(from: view, viewSlope: Self.viewSlope, depth: Float(depth), rainSpeed: settings.rainSpeed, now: now)
            ?? ShotUniforms()
        corridor = built.map { ((view.forward - $0.structure.forward) * depth, $0.structure.length) }
        // Wide enough for the camera's turns. The limit keeps this sensible on ultrawide screens.
        let turned = BulletTime.widestSwing
        let halfWidth = depth * (tan(min(atan(Self.viewSlope * aspect) + turned, 1.36)) - tan(turned) + 0.25)
        glViewport(0, 0, GLsizei(width), GLsizei(height))
        glClearColor(0, 0, 0, 1)
        glDepthMask(GLboolean(GL_TRUE))
        glClear(GLbitfield(GL_COLOR_BUFFER_BIT) | GLbitfield(GL_DEPTH_BUFFER_BIT))

        let fade = min(time / 1.5, 1) * (show.map { $0.act.rainLevel(at: now - $0.begun) } ?? 1)
        let camera = Self.cameraMatrix(view, focal: focal, width: width, height: height, near: normalDistance * 0.05)
        let origin = built?.structure.origin(from: view) ?? SIMD3(0, Float(-view.height * depth), 0)
        func use(_ program: Program) {
            program.use()
            glUniformMatrix4fv(program.place("camera"), 1, GLboolean(GL_FALSE), camera)
            glUniform3f(program.place("origin"), origin.x, origin.y, origin.z)
            glUniform3f(program.place("trailColour"), settings.trail.x, settings.trail.y, settings.trail.z)
            glUniform2f(program.place("facing"), sin(view.yaw), cos(view.yaw))
            glUniform1f(program.place("depth"), Float(depth))
            glUniform1f(program.place("fallen"), Float(progress.fallen))
            glUniform1f(program.place("time"), Float(time))
            glUniform1f(program.place("fade"), Float(fade))
            glUniform1ui(program.place("seed"), places.seed)
            glUniform1ui(program.place("glyphs"), GLuint(Glyphs.rain.count))
        }

        // Surfaces first, so that they hide what is behind them. Characters never hide each other.
        if let built = built {
            glEnable(GLenum(GL_DEPTH_TEST))
            use(hiding)
            glBindVertexArray(built.hiding)
            glDrawArrays(GLenum(GL_TRIANGLES), 0, GLsizei(built.structure.hiding.count))
        } else {
            glDisable(GLenum(GL_DEPTH_TEST))   // costs time, and nothing is hidden in open rain
        }
        glDepthMask(GLboolean(GL_FALSE))

        use(rain)
        set(shot, in: rain)
        let rainView = RainView(
            camera: camera, facing: [sin(view.yaw), cos(view.yaw)], depth: Float(depth), halfWidth: Float(halfWidth),
            sideways: Float(view.sideways * depth), rise: origin.y, forward: view.forward, fallen: Float(progress.fallen),
            gap: built?.structure.gap(from: view) ?? .zero, clearWidth: Float(Structure.clearWidth),
            centre: origin.x, takeover: takeover.map {
                SIMD4(Float(($0.sideways - view.sideways) * depth), Float(($0.forward - view.forward) * depth),
                      Float($0.reach(at: time) * depth), Float($0.strength(at: time)))
            } ?? .zero, centres: built?.structure.centres ?? [])
        let lit = places.stretches(in: rainView)
        glBindVertexArray(stretches.array)
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), stretches.buffer)
        lit.withUnsafeBytes { glBufferData(GLenum(GL_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, GLenum(GL_STREAM_DRAW)) }
        glDrawArraysInstanced(GLenum(GL_TRIANGLE_STRIP), 0, 4, GLsizei(lit.count))

        if let sight = sight {
            let struck = places.struckColumns(in: rainView, by: shot, debrisClock: { Float(sight.shot.debrisClock(at: Double($0))) },
                                              edge: Float(Self.viewSlope * aspect + turned))
            use(debris)
            set(shot, in: debris)
            glBindVertexArray(struckColumns.array)
            glBindBuffer(GLenum(GL_ARRAY_BUFFER), struckColumns.buffer)
            struck.withUnsafeBytes { glBufferData(GLenum(GL_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, GLenum(GL_STREAM_DRAW)) }
            glDrawArraysInstanced(GLenum(GL_TRIANGLE_STRIP), 0, 4, GLsizei(struck.count * Shot.rowsPerColumn))
            use(bullet)
            set(shot, in: bullet)
            glBindVertexArray(unfilled)
            glDrawArraysInstanced(GLenum(GL_TRIANGLE_STRIP), 0, 4, GLsizei(Shot.bulletCharacters))
        }

        if !surprises.isEmpty {
            use(surprise)
            glBindVertexArray(unfilled)
            for it in surprises { draw(it, from: view, depth: depth) }
        }

        if let show = show {
            let shown = show.act.characters(at: now - show.begun, aspect: aspect)
            use(screen)
            glBindVertexArray(onScreen.array)
            glBindBuffer(GLenum(GL_ARRAY_BUFFER), onScreen.buffer)
            shown.withUnsafeBytes { glBufferData(GLenum(GL_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, GLenum(GL_STREAM_DRAW)) }
            glDrawArraysInstanced(GLenum(GL_TRIANGLE_STRIP), 0, 4, GLsizei(shown.count))
        }

        guard let built = built else { return }
        use(walls)
        glBindVertexArray(built.walls)
        glDrawArraysInstanced(GLenum(GL_TRIANGLE_STRIP), 0, 4, GLsizei(built.structure.columns.count))
        guard !built.structure.floor.isEmpty else { return }   // the tunnel has none
        use(floor)
        glBindVertexArray(built.floor)
        glDrawArrays(GLenum(GL_TRIANGLE_STRIP), 0, GLsizei(built.structure.floor.count))
    }

    // Now and then the rain gives way to a typed message or the time.
    private func updateShow() {
        if let current = show, now - current.begun > current.act.length {
            show = nil
            rest(for: 2...5)
        }
        var isDue = now >= nextShow, isMessage = Bool.random()
        switch only {
        case .corridor?, .box?, .ball?, .duel?, .explosions?: return
        case .bullet?, .bulletBox?, .bulletBall?, .bulletClock?, .bullets?: return
        case .clock?: (isDue, isMessage) = (now > 2, false)
        case .message?: (isDue, isMessage) = (now > 2, true)
        case nil: break
        }
        guard let wait = settings.surprises.showWait, isDue, !isShotDue, !isQuiet, show == nil, surprises.isEmpty, bulletTime == nil, sight == nil, built == nil else { return }
        let act: Show = isMessage ? nextMessage() : ClockFace()
        show = (now, act)
        nextShow = now + act.length + .random(in: wait)
    }

    private func nextMessage() -> Message {
        if settings.announcesUpdates, !isSmall, let version = takeAnnouncement() {
            return Message(["A new version is out, Neo...", "CodeRain \(version)"])
        }
        return .random(greetsByName: settings.greetsByName)
    }

    private var isQuiet: Bool { now < quietUntil }

    private func rest(for seconds: ClosedRange<Double>) {
        quietUntil = max(quietUntil, now + .random(in: seconds))
    }

    // Now and then a box or a ball appears, and explodes.
    private func updateSurprises() {
        if !surprises.isEmpty {
            surprises.removeAll { $0.isFinished(at: time, shotAge: shotAge) }
            if surprises.isEmpty { rest(for: 2...5) }
        }
        if let current = bulletTime, now - current.begun > BulletTime.length { bulletTime = nil }
        if let current = takeover, time - current.born > Takeover.length { takeover = nil }
        for i in surprises.indices where !surprises[i].hasExploded && time - surprises[i].born >= surprises[i].fuse {
            surprises[i].hasExploded = true
            explode(surprises[i])
        }

        var isDue = time >= nextSurprise, isDuel = Int.random(in: 0..<6) == 0
        var slowsTime = isDuel || Int.random(in: 0..<3) == 0, kind = Surprise.Kind.allCases.randomElement()!
        switch only {
        case .box?: (isDue, isDuel, slowsTime, kind) = (now > 2, false, false, .neo)
        case .ball?: (isDue, isDuel, slowsTime, kind) = (now > 2, false, false, .smith)
        case .duel?: (isDue, isDuel, slowsTime) = (now > 2, true, true)
        case .explosions?: isDue = now > 2 && bulletTime == nil && takeover == nil   // each one to its end
        case nil: break
        default: return
        }
        guard let wait = settings.surprises.wait, isDue, !isShotDue, !isQuiet, surprises.isEmpty, built == nil, sight == nil, show == nil else { return }
        nextSurprise = time + .random(in: wait)

        let fuse = Double.random(in: 2.5...6)
        func make(_ kind: Surprise.Kind, across: Double) -> Surprise {
            Surprise(kind, across: across, fuse: fuse, slowsTime: slowsTime, at: time, flown: progress.flown, along: path,
                     flySpeed: settings.flySpeed, reach: reach)
        }
        if isDuel {
            // A duel: both at once, on opposite sides.
            let side = Bool.random() ? 1.0 : -1.0
            surprises = [make(.neo, across: side * .random(in: 0.25...0.6)), make(.smith, across: -side * .random(in: 0.25...0.6))]
        } else {
            surprises = [make(kind, across: .random(in: -0.65...0.65))]
        }
    }

    private func explode(_ it: Surprise) {
        if it.kind == .smith { takeover = Takeover(born: time, forward: it.forward, sideways: it.sideways) }
        if it.slowsTime, bulletTime == nil {
            // Swing back across the path's own turn, so the view never turns too far.
            let pose = path.pose(at: time, distance: progress.flown, flySpeed: settings.flySpeed)
            bulletTime = BulletTime(begun: now, forward: it.forward, sideways: it.sideways, direction: pose.yaw > 0 ? -1 : 1)
        }
    }

    private var shotAge: Double? { sight.map { now - $0.begun } }

    // Nothing else starts once a bullet is due, so that the view soon clears for it.
    private var isShotDue: Bool { settings.surprises != .off && now >= nextShot }

    private var isOpenRain: Bool {
        surprises.isEmpty && bulletTime == nil && takeover == nil && show == nil && built == nil && sight == nil
            && !isQuiet && settings.surprises != .off
    }

    private func updateShot() {
        if let current = sight, now - current.begun > current.shot.length {
            sight = nil
            clearTarget()   // in case the bullet never reached it
            rest(for: 2...5)
        }
        if let appeared = targetAppeared, now - appeared > 30 { clearTarget() }
        if isShotDue { fireShot() }
        guard let shot = sight?.shot, let age = shotAge, let frame = sight?.frame else { return }

        if let show = show, let clock = show.act as? ClockFace, clock.hit == nil, age >= Shot.aims {
            var aimed = shot
            let middle = SIMD2(Double(frame.midX), Double(frame.midY))
            aimed.aim(at: middle + SIMD2(Double(frame.width) * .random(in: -0.15...0.15), Double(frame.height) * .random(in: -0.06...0.06)),
                      away: aimed.away, isGold: true)
            share(aimed)
            clock.hit = ClockFace.Hit(shot: aimed, fired: now - age - show.begun, frame: frame)
        }

        // A bullet meant for a box or a ball on this screen.
        guard let camera = camera, let target = surprises.firstIndex(where: { !$0.hasExploded }) else { return }
        if let strikes = shot.strikes {
            guard age >= strikes else { return }
            surprises[target].strike(by: shot, at: time, facing: Double(camera.yaw))
            explode(surprises[target])
        } else if age >= Shot.aims {
            let it = surprises[target]
            let place = camera.place(of: SIMD3(it.sideways, it.height, it.forward))
            guard place.z > 0.03 else { return clearTarget() }   // too close to hit
            let points = Double(frame.height) / 2 / Self.viewSlope
            var aimed = shot
            aimed.aim(at: SIMD2(Double(frame.midX), Double(frame.midY)) + SIMD2(place.x, place.y) / place.z * points, away: place.z,
                      isGold: it.kind == .neo)   // so it stands out from what it hits
            share(aimed)
        }
    }

    // Gives every screen that a bullet crosses its new line.
    private func share(_ aimed: Shot) {
        for other in others where other.renderer.sight?.shot.seed == aimed.seed { other.renderer.sight?.shot = aimed }
        sight?.shot = aimed
    }

    // Fires one bullet across every screen that stands beside this one. Waits if any of them is
    // busy, as a bullet that vanished between screens would look wrong. Now and then something for
    // it to hit appears on one of them first.
    private func fireShot() {
        guard let wait = settings.surprises.shotWait else { return }
        var row = [self] + others.map(\.renderer).filter { $0.isBeside(self) }
        let aimed = row.first { $0.targetAppeared != nil }
        if let target = aimed {
            guard target.now - target.targetAppeared! >= Self.targetTime else { return }
            target.targetAppeared = nil
        } else {
            guard row.allSatisfy(\.isOpenRain) else { return }
            var needsTarget = Int.random(in: 0..<3) == 0
            switch only {
            case .bullet?: needsTarget = false
            case .bulletBox?, .bulletBall?, .bulletClock?: needsTarget = true
            default: break
            }
            if needsTarget {
                for screen in row { screen.nextShot = screen.now }   // so nothing else starts on any of them
                row.randomElement()!.addTarget()
                return
            }
        }
        var shot = Shot(across: row.map(\.frame), viewSlope: Self.viewSlope)
        if shot == nil {   // the screens stand too unevenly to share one
            row = row.filter { $0 === (aimed ?? self) }
            shot = Shot(across: row.map(\.frame), viewSlope: Self.viewSlope)
        }
        guard let shot = shot else { return }
        let pause = only == nil ? Double.random(in: wait) : 1
        for screen in row {
            // Each screen keeps its own time, last updated at its own latest frame.
            screen.sight = Shot.Sight(shot, begun: screen.now + ran - screen.ran, frame: screen.frame)
            screen.nextShot = screen.now + pause
        }
    }

    private func isBeside(_ other: Renderer) -> Bool {
        let shared = min(frame.maxY, other.frame.maxY) - max(frame.minY, other.frame.minY)
        return (frame.minX >= other.frame.maxX || frame.maxX <= other.frame.minX) && shared > min(frame.height, other.frame.height) / 2
    }

    private func clearTarget() {
        targetAppeared = nil
        surprises.removeAll { !$0.hasExploded && $0.fuse == Surprise.waits }
        if let clock = show?.act as? ClockFace, clock.length == .infinity { show = nil }
    }

    private func addTarget() {
        var isClock = Int.random(in: 0..<3) == 0, kind = Surprise.Kind.allCases.randomElement()!
        switch only {
        case .bulletBox?: (isClock, kind) = (false, .neo)
        case .bulletBall?: (isClock, kind) = (false, .smith)
        case .bulletClock?: isClock = true
        default: break
        }
        targetAppeared = now
        if isClock {
            show = (now, ClockFace(waits: true))
            nextShow = now + 20 + .random(in: settings.surprises.showWait ?? 0...0)
        } else {
            surprises = [Surprise(kind, across: .random(in: -0.5...0.5), fuse: Self.targetTime + 0.5, waits: true, slowsTime: false,
                                  at: time, flown: progress.flown, along: path, flySpeed: settings.flySpeed, reach: reach)]
        }
    }

    private func set(_ shot: ShotUniforms, in program: Program) {
        glUniform2f(program.place("shot.origin"), shot.origin.x, shot.origin.y)
        glUniform2f(program.place("shot.facing"), shot.facing.x, shot.facing.y)
        for (name, value) in [("start", shot.start), ("speed", shot.speed), ("height", shot.height), ("tilt", shot.tilt),
                              ("away", shot.away), ("size", shot.size), ("gap", shot.gap), ("force", shot.force),
                              ("release", shot.release), ("age", shot.age), ("fallen", shot.fallen), ("fallRate", shot.fallRate)] {
            glUniform1f(program.place("shot." + name), value)
        }
        glUniform1i(program.place("shot.isGold"), GLint(shot.isGold))
        glUniform1ui(program.place("shot.seed"), shot.seed)
    }

    private func draw(_ it: Surprise, from view: CameraView, depth: Double) {
        func set(_ name: String, _ value: SIMD3<Float>) { glUniform3f(surprise.place(name), value.x, value.y, value.z) }
        func set(_ name: String, _ value: Double) { glUniform1f(surprise.place(name), Float(value)) }
        func set(_ name: String, _ value: UInt32) { glUniform1ui(surprise.place(name), value) }
        set("centre", SIMD3<Float>(SIMD3(it.sideways - view.sideways, it.height, it.forward - view.forward) * depth))
        set("axis", it.axis)
        set("push", SIMD3<Float>(it.push * depth))
        set("age", it.age(at: time, shotAge: shotAge))
        set("fuse", it.fuse)
        set("spin", it.spin)
        set("force", it.force)
        set("squeeze", it.isStruck ? 0 : 0.3)
        glUniform1i(surprise.place("isBall"), it.kind == .smith ? 1 : 0)
        set("sideCount", UInt32(it.side))
        set("count", UInt32(it.count))
        set("surpriseSeed", it.seed)
        glDrawArraysInstanced(GLenum(GL_TRIANGLE_STRIP), 0, 4, GLsizei(it.count))
    }

    // Now and then the rain ahead lines up into something to fly through.
    private func updateStructure(depth: Double) {
        if let current = built?.structure {
            // A new character or screen size changes the scale, so it would no longer fit the path.
            // And when the camera hardly moves, it would stay for good and keep everything else away.
            let isPassed = progress.flown / CameraPath.secondsPerDepth > current.forward + (current.length + 6) / current.depth
            if isPassed || current.depth != depth || settings.flySpeed < Self.slowestForStructures {
                built = nil
                rest(for: 4...9)
                nextStructure = time + .random(in: settings.surprises.structureWait ?? 0...0)
            }
        }
        guard settings.surprises != .off, settings.flySpeed >= Self.slowestForStructures, built == nil, surprises.isEmpty, bulletTime == nil, takeover == nil, sight == nil, show == nil, !isShotDue, !isQuiet, time >= nextStructure, !path.isOnDetour(at: progress.flown) else { return }
        let kind: Structure.Kind
        switch only {
        case .corridor(let chosen)?: kind = chosen
        case nil:
            guard let next = Structure.Kind.random(after: lastStructure) else { return }
            kind = next
        default: return
        }
        lastStructure = kind
        built = BuiltStructure(.make(kind, flown: progress.flown, depth: depth, path: &path))
    }

    private static func makeStretches() -> (array: GLuint, buffer: GLuint) {
        var array: GLuint = 0, buffer: GLuint = 0
        glGenVertexArrays(1, &array)
        glGenBuffers(1, &buffer)
        glBindVertexArray(array)
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), buffer)
        let size = GLsizei(MemoryLayout<RainStretch>.stride)
        func at(_ part: PartialKeyPath<RainStretch>) -> UnsafeRawPointer? {
            UnsafeRawPointer(bitPattern: MemoryLayout<RainStretch>.offset(of: part)!)
        }
        glVertexAttribPointer(0, 4, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.place))
        glVertexAttribPointer(1, 2, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.trail))
        glVertexAttribIPointer(2, 4, GLenum(GL_INT), size, at(\.front))
        glVertexAttribPointer(3, 2, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.light))
        glVertexAttribIPointer(4, 2, GLenum(GL_UNSIGNED_INT), size, at(\.id))
        for slot in 0..<GLuint(5) {
            glEnableVertexAttribArray(slot)
            glVertexAttribDivisor(slot, 1)   // one for each stretch, not each corner
        }
        return (array, buffer)
    }

    private static func makeOnScreen() -> (array: GLuint, buffer: GLuint) {
        var array: GLuint = 0, buffer: GLuint = 0
        glGenVertexArrays(1, &array)
        glGenBuffers(1, &buffer)
        glBindVertexArray(array)
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), buffer)
        let size = GLsizei(MemoryLayout<ScreenCharacter>.stride)
        func at(_ part: PartialKeyPath<ScreenCharacter>) -> UnsafeRawPointer? {
            UnsafeRawPointer(bitPattern: MemoryLayout<ScreenCharacter>.offset(of: part)!)
        }
        glVertexAttribPointer(0, 2, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.centre))
        glVertexAttribPointer(1, 2, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.size))
        glVertexAttribIPointer(2, 1, GLenum(GL_UNSIGNED_INT), size, at(\.glyph))
        glVertexAttribPointer(3, 4, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.light))   // up to the angle
        for slot in 0..<GLuint(4) {
            glEnableVertexAttribArray(slot)
            glVertexAttribDivisor(slot, 1)
        }
        return (array, buffer)
    }

    private static func makeStruckColumns() -> (array: GLuint, buffer: GLuint) {
        var array: GLuint = 0, buffer: GLuint = 0
        glGenVertexArrays(1, &array)
        glGenBuffers(1, &buffer)
        glBindVertexArray(array)
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), buffer)
        let size = GLsizei(MemoryLayout<RainColumn>.stride)
        glVertexAttribPointer(0, 2, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, nil)
        glVertexAttribIPointer(1, 1, GLenum(GL_UNSIGNED_INT), size, UnsafeRawPointer(bitPattern: MemoryLayout<RainColumn>.offset(of: \.id)!))
        for slot in 0..<GLuint(2) {
            glEnableVertexAttribArray(slot)
            glVertexAttribDivisor(slot, GLuint(Shot.rowsPerColumn))   // one for all the rows of a column
        }
        return (array, buffer)
    }

    // Column by column, as OpenGL expects.
    private static func cameraMatrix(_ view: CameraView, focal: Double, width: Int, height: Int, near: Double) -> [Float] {
        let turn = simd_quatd(angle: Double(view.bank), axis: [0, 0, 1]) * simd_quatd(angle: Double(view.pitch), axis: [1, 0, 0])
            * simd_quatd(angle: -Double(view.yaw), axis: [0, 1, 0])
        let turned = [SIMD3<Double>(1, 0, 0), [0, 1, 0], [0, 0, 1]].flatMap { axis -> [Double] in
            let v = turn.act(axis)
            return [2 * focal / Double(width) * v.x, 2 * focal / Double(height) * v.y, v.z, v.z]
        }
        return (turned + [0, 0, -near, 0]).map { Float($0) }
    }

    fileprivate static func link(_ vertex: String, _ fragment: String) throws -> GLuint {
        let program = glCreateProgram()
        for (kind, source) in [(GL_VERTEX_SHADER, vertex), (GL_FRAGMENT_SHADER, fragment)] {
            let shader = glCreateShader(GLenum(kind))
            source.withCString { text in
                var text: UnsafePointer<GLchar>? = text
                glShaderSource(shader, 1, &text, nil)
            }
            glCompileShader(shader)
            var worked: GLint = 0
            glGetShaderiv(shader, GLenum(GL_COMPILE_STATUS), &worked)
            guard worked != 0 else { throw Failure("A shader did not compile: " + log(shader, glGetShaderInfoLog)) }
            glAttachShader(program, shader)
            glDeleteShader(shader)
        }
        glLinkProgram(program)
        var worked: GLint = 0
        glGetProgramiv(program, GLenum(GL_LINK_STATUS), &worked)
        guard worked != 0 else { throw Failure("The shaders did not link: " + log(program, glGetProgramInfoLog)) }
        return program
    }

    private static func log(_ thing: GLuint,
                            _ read: (GLuint, GLsizei, UnsafeMutablePointer<GLsizei>?, UnsafeMutablePointer<GLchar>?) -> Void) -> String {
        var text = [GLchar](repeating: 0, count: 4096)
        read(thing, GLsizei(text.count), nil, &text)
        return String(cString: text)
    }

    // Reads the picture from make-glyphs.py into a texture array, one slice per character.
    private static func loadGlyphs(_ file: URL) throws {
        guard let data = try? Data(contentsOf: file) else { throw Failure("Cannot read \(file.path)") }
        let size = glyphWidth * glyphHeight, count = data.count / size
        let header = "P5\n\(glyphWidth) \(glyphHeight * count)\n255\n"
        guard count == Glyphs.rain.count + Glyphs.text.count, data.count == header.utf8.count + size * count, data.starts(with: Array(header.utf8)) else {
            throw Failure("\(file.path) is not a picture of characters")
        }
        var texture: GLuint = 0
        let kind = GLenum(GL_TEXTURE_2D_ARRAY)
        glGenTextures(1, &texture)
        glBindTexture(kind, texture)
        glPixelStorei(GLenum(GL_UNPACK_ALIGNMENT), 1)
        data.dropFirst(header.utf8.count).withUnsafeBytes {
            glTexImage3D(kind, 0, GL_R8, GLsizei(glyphWidth), GLsizei(glyphHeight), GLsizei(count), 0,
                         GLenum(GL_RED), GLenum(GL_UNSIGNED_BYTE), $0.baseAddress)
        }
        glGenerateMipmap(kind)
        glTexParameteri(kind, GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR_MIPMAP_LINEAR)
        glTexParameteri(kind, GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
        glTexParameteri(kind, GLenum(GL_TEXTURE_WRAP_S), GL_CLAMP_TO_EDGE)
        glTexParameteri(kind, GLenum(GL_TEXTURE_WRAP_T), GL_CLAMP_TO_EDGE)
    }
}
