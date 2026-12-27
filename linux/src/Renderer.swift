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
        items.withUnsafeBytes { glBufferData(GLenum(GL_ARRAY_BUFFER), $0.count, $0.baseAddress, GLenum(GL_STATIC_DRAW)) }
    }
}

// Something to check on its own.
enum Scene {
    case corridor(Structure.Kind), clock, comet, clockHit

    static let all: [(name: String, scene: Scene)] = Structure.Kind.allCases.map { ("\($0)", .corridor($0)) }
        + [("clock", .clock), ("comet", .comet), ("clockHit", .clockHit)]
}

// Flies through the rain and draws it into the current OpenGL ES context, which needs a depth buffer.
struct Renderer {
    private static let viewSlope = 0.577   // half the screen height per unit of distance: 60 degrees

    private let settings: Settings
    private let rain, walls, floor, hiding, screen: Program
    private let onScreen: (array: GLuint, buffer: GLuint)    // the clock and the comet, filled again for each frame
    private let stretches: (array: GLuint, buffer: GLuint)   // the rain in view, filled again for each frame
    private let glyphCount: Int
    private var path = CameraPath()
    private let places = Rain(seed: .random(in: 0..<100_000))
    private var progress = Progress()
    private var time = 0.0             // slows down for a comet
    private var now = 0.0              // does not
    private var built: BuiltStructure?
    private var nextStructure: Double
    private var lastStructure: Structure.Kind?
    private let only: Scene?
    private var clock: Clock?
    private var comet: Comet?
    private var nextClock = Double.random(in: 15...35)
    private var nextComet = Double.random(in: 120...300)   // sooner than later ones, as many runs are short

    // Seconds since the clock or the comet began.
    var age: Double? { (clock?.begun ?? comet?.begun).map { now - $0 } }

    // How far the camera is past the start of the corridor, in column widths, and how long that is.
    private(set) var corridor: (passed: Double, length: Double)?

    // The first corridor starts to form after this many seconds.
    init(settings: Settings, glyphs: URL, firstCorridor: Double, only: Scene? = nil) throws {
        self.settings = settings
        self.only = only
        nextStructure = firstCorridor
        rain = try Program(Shaders.rainVertex, Shaders.rainFragment)
        walls = try Program(Shaders.wallVertex, Shaders.wallFragment)
        floor = try Program(Shaders.floorVertex, Shaders.floorFragment)
        hiding = try Program(Shaders.hidingVertex, Shaders.hidingFragment)
        screen = try Program(Shaders.screenVertex, Shaders.screenFragment)
        glyphCount = try Self.loadGlyphs(glyphs)

        stretches = Self.makeStretches()
        onScreen = Self.makeOnScreen()
        // Light adds up, so everything can be drawn in any order without sorting.
        glEnable(GLenum(GL_BLEND))
        glBlendFunc(GLenum(GL_ONE), GLenum(GL_ONE))
    }

    // `scale` is the number of pixels per point.
    mutating func draw(elapsed: Double, width: Int, height: Int, scale: Double) {
        let step = min(max(elapsed, 0), 0.25)   // after a pause, carry on from where we were
        now += step
        time += step * (comet.map { $0.rate(at: now - $0.begun) } ?? 1)
        // The usual drift in speed would rush the bends, so it stops a while before they begin.
        let isNear = built.map { $0.structure.forward - progress.flown / CameraPath.secondsPerDepth < 0.5 } ?? false
        progress.advance(to: time, along: path, settings: settings, isSteady: isNear, flight: 1)
        let aspect = Double(width) / Double(height)
        let focal = Double(height) / 2 / Self.viewSlope
        let normalDistance = focal / (settings.cellWidth * scale)   // where characters appear at their set size
        let depth = normalDistance * 3
        updateShows(aspect: aspect)
        updateStructure(depth: depth)
        let pose = path.pose(at: time, distance: progress.flown, flySpeed: settings.flySpeed)
        let view = CameraView(pose: pose, flown: progress.flown, bulletTime: nil, now: time)
        corridor = built.map { ((view.forward - $0.structure.forward) * depth, $0.structure.length) }
        // Wide enough for the camera's turns. The limit keeps this sensible on ultrawide screens.
        let turned = BulletTime.widestSwing
        let halfWidth = depth * (tan(min(atan(Self.viewSlope * aspect) + turned, 1.36)) - tan(turned) + 0.25)
        glViewport(0, 0, GLsizei(width), GLsizei(height))
        glClearColor(settings.backdrop.x, settings.backdrop.y, settings.backdrop.z, 1)
        glDepthMask(GLboolean(GL_TRUE))
        glClear(GLbitfield(GL_COLOR_BUFFER_BIT) | GLbitfield(GL_DEPTH_BUFFER_BIT))

        let camera = Self.cameraMatrix(view, focal: focal, width: width, height: height, near: normalDistance * 0.05)
        let origin = built?.structure.origin(from: view) ?? SIMD3(0, Float(-view.height * depth), 0)
        func use(_ program: Program) {
            program.use()
            glUniformMatrix4fv(program.place("camera"), 1, GLboolean(GL_FALSE), camera)
            glUniform3f(program.place("origin"), origin.x, origin.y, origin.z)
            glUniform3f(program.place("trailColour"), settings.trail.x, settings.trail.y, settings.trail.z)
            glUniform3f(program.place("accent"), settings.accent.x, settings.accent.y, settings.accent.z)
            glUniform2f(program.place("facing"), sin(view.yaw), cos(view.yaw))
            glUniform1f(program.place("depth"), Float(depth))
            glUniform1f(program.place("fallen"), Float(progress.fallen))
            glUniform1f(program.place("time"), Float(time))
            glUniform1f(program.place("fade"), Float(min(time / 1.5, 1)))
            glUniform1ui(program.place("seed"), places.seed)
            glUniform1ui(program.place("glyphs"), GLuint(glyphCount))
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
        if let clock = clock { glUniform1f(rain.place("fade"), Float(min(time / 1.5, 1) * clock.rainLevel(at: now - clock.begun))) }
        let lit = places.stretches(in: RainView(
            camera: camera, facing: [sin(view.yaw), cos(view.yaw)], depth: Float(depth), halfWidth: Float(halfWidth),
            sideways: Float(view.sideways * depth), rise: origin.y, forward: view.forward, fallen: Float(progress.fallen),
            gap: built?.structure.gap(from: view) ?? .zero, clearWidth: Float(Structure.clearWidth),
            centre: origin.x, centres: built?.structure.centres ?? []))
        glBindVertexArray(stretches.array)
        glBindBuffer(GLenum(GL_ARRAY_BUFFER), stretches.buffer)
        lit.withUnsafeBytes { glBufferData(GLenum(GL_ARRAY_BUFFER), $0.count, $0.baseAddress, GLenum(GL_STREAM_DRAW)) }
        glDrawArraysInstanced(GLenum(GL_TRIANGLE_STRIP), 0, 4, GLsizei(lit.count))

        let shown = (clock?.glyphs(now: now, aspect: aspect) ?? []) + (comet?.glyphs(now: now) ?? [])
        if !shown.isEmpty {
            use(screen)
            glUniform1f(screen.place("aspect"), Float(aspect))
            glBindVertexArray(onScreen.array)
            glBindBuffer(GLenum(GL_ARRAY_BUFFER), onScreen.buffer)
            shown.withUnsafeBytes { glBufferData(GLenum(GL_ARRAY_BUFFER), $0.count, $0.baseAddress, GLenum(GL_STREAM_DRAW)) }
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

    // The clock and the comet come in open rain only. Half the comets are aimed at a clock.
    private mutating func updateShows(aspect: Double) {
        if let current = comet, now - current.begun > current.length { comet = nil }
        if let current = clock, now - current.begun > current.length {
            clock = nil
            if comet == nil { nextStructure = max(nextStructure, time + 2) }
        }
        guard clock == nil, comet == nil, built == nil else { return }
        var isComet = now >= nextComet, isAimed = Bool.random(), isClock = now >= nextClock
        switch only {
        case .corridor?: return
        case .clock?: (isComet, isClock) = (false, now > 2)
        case .comet?: (isComet, isAimed) = (now > 2, false)
        case .clockHit?: (isComet, isAimed) = (now > 2, true)
        case nil: break
        }
        if isComet {
            let new = Comet(begun: now + (isAimed ? 3 : 0), aspect: aspect, through: isAimed ? [0, .random(in: -0.15...0.15)] : nil)
            comet = new
            if isAimed { clock = Clock(begun: now, colour: settings.trail, hit: new) }
            nextComet = now + .random(in: 600...900)
            nextClock = max(nextClock, now + 20)
        } else if isClock {
            clock = Clock(begun: now, colour: settings.trail)
            nextClock = now + .random(in: 45...120)
        }
    }

    // Now and then the rain ahead lines up into something to fly through.
    private mutating func updateStructure(depth: Double) {
        if let current = built?.structure {
            // A new character or screen size changes the scale, so it would no longer fit the path.
            let isPassed = progress.flown / CameraPath.secondsPerDepth > current.forward + (current.length + 6) / current.depth
            if isPassed || current.depth != depth {
                built = nil
                nextStructure = time + .random(in: 90...180)   // as on the Mac
            }
        }
        guard built == nil, clock == nil, comet == nil, time >= nextStructure, !path.isOnDetour(at: progress.flown) else { return }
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
        let size = GLsizei(MemoryLayout<ScreenGlyph>.stride)
        func at(_ part: PartialKeyPath<ScreenGlyph>) -> UnsafeRawPointer? {
            UnsafeRawPointer(bitPattern: MemoryLayout<ScreenGlyph>.offset(of: part)!)
        }
        glVertexAttribPointer(0, 2, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.centre))
        glVertexAttribPointer(1, 2, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.size))
        glVertexAttribPointer(2, 4, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.colour))
        glVertexAttribPointer(3, 1, GLenum(GL_FLOAT), GLboolean(GL_FALSE), size, at(\.angle))
        glVertexAttribIPointer(4, 1, GLenum(GL_UNSIGNED_INT), size, at(\.id))
        for slot in 0..<GLuint(5) {
            glEnableVertexAttribArray(slot)
            glVertexAttribDivisor(slot, 1)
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
    private static func loadGlyphs(_ file: URL) throws -> Int {
        guard let data = try? Data(contentsOf: file) else { throw Failure("Cannot read \(file.path)") }
        let size = glyphWidth * glyphHeight, count = data.count / size
        let header = "P5\n\(glyphWidth) \(glyphHeight * count)\n255\n"
        guard count > 0, data.count == header.utf8.count + size * count, data.starts(with: Array(header.utf8)) else {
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
        return count
    }
}
