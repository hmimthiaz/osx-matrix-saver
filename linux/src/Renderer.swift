import CSystem
import Foundation
import simd

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// Flies through the rain and draws it into the current OpenGL ES context.
struct Renderer {
    private static let viewSlope = 0.577   // half the screen height per unit of distance: 60 degrees

    private let settings: Settings
    private let program: GLuint
    private let glyphCount: Int
    private let path = CameraPath()
    private let seed = UInt32.random(in: 0..<100_000)
    private var progress = Progress()
    private var time = 0.0

    init(settings: Settings, glyphs: URL) throws {
        self.settings = settings
        program = try Self.link(Shaders.rainVertex, Shaders.rainFragment)
        glyphCount = try Self.loadGlyphs(glyphs)

        // There are no buffers, as the shader works everything out, but drawing needs a vertex array.
        var vertices: GLuint = 0
        glGenVertexArrays(1, &vertices)
        glBindVertexArray(vertices)
        // Light adds up, so everything can be drawn in any order without sorting.
        glEnable(GLenum(GL_BLEND))
        glBlendFunc(GLenum(GL_ONE), GLenum(GL_ONE))
    }

    // `scale` is the number of pixels per point.
    mutating func draw(elapsed: Double, width: Int, height: Int, scale: Double) {
        time += min(max(elapsed, 0), 0.25)   // after a pause, carry on from where we were
        progress.advance(to: time, along: path, settings: settings, isSteady: false, flight: 1)

        let pose = path.pose(at: time, distance: progress.flown, flySpeed: settings.flySpeed)
        let view = CameraView(pose: pose, flown: progress.flown, bulletTime: nil, now: time)
        let aspect = Double(width) / Double(height)
        let focal = Double(height) / 2 / Self.viewSlope
        let normalDistance = focal / (settings.cellWidth * scale)   // where characters appear at their set size
        let depth = normalDistance * 3
        // Wide enough for the camera's turns. The limit keeps this sensible on ultrawide screens.
        let turned = BulletTime.widestSwing
        let halfWidth = depth * (tan(min(atan(Self.viewSlope * aspect) + turned, 1.36)) - tan(turned) + 0.25)
        let columns = Int(halfWidth * 7), repeats = self.repeats(view, depth: depth, halfWidth: halfWidth, aspect: aspect)
        let lap = view.forward.rounded(.down)

        glViewport(0, 0, GLsizei(width), GLsizei(height))
        glClearColor(settings.backdrop.x, settings.backdrop.y, settings.backdrop.z, 1)
        glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
        glUseProgram(program)
        let camera = Self.cameraMatrix(view, focal: focal, width: width, height: height, near: normalDistance * 0.05)
        glUniformMatrix4fv(place("camera"), 1, GLboolean(GL_FALSE), camera)
        glUniform3f(place("trailColour"), settings.trail.x, settings.trail.y, settings.trail.z)
        glUniform3f(place("accent"), settings.accent.x, settings.accent.y, settings.accent.z)
        glUniform2f(place("facing"), sin(view.yaw), cos(view.yaw))
        glUniform1f(place("depth"), Float(depth))
        glUniform1f(place("halfWidth"), Float(halfWidth))
        glUniform1f(place("sideways"), Float(view.sideways * depth))
        glUniform1f(place("rise"), Float(-view.height * depth))
        glUniform1f(place("travel"), Float(view.forward - lap))
        glUniform1f(place("fallen"), Float(progress.fallen))
        glUniform1f(place("time"), Float(time))
        glUniform1f(place("fade"), Float(min(time / 1.5, 1)))
        glUniform1ui(place("lap"), GLuint(truncatingIfNeeded: Int(lap)))
        glUniform1ui(place("columns"), GLuint(columns))
        glUniform1ui(place("repeats"), GLuint(repeats))
        glUniform1ui(place("seed"), seed)
        glUniform1ui(place("glyphs"), GLuint(glyphCount))
        glDrawArraysInstanced(GLenum(GL_TRIANGLE_STRIP), 0, 4, GLsizei(columns * 2 * repeats))
    }

    private func place(_ name: String) -> GLint { glGetUniformLocation(program, name) }

    // How often one drop can come up in the height of the view. It repeats every 60 rows at least,
    // and is 34 long at most. When the camera turns, columns at one side are further from it.
    private func repeats(_ camera: CameraView, depth: Double, halfWidth: Double, aspect: Double) -> Int {
        let yaw = abs(Double(camera.yaw)), pitch = abs(Double(camera.pitch)), half = atan(Self.viewSlope)
        let atEdge = cos(yaw) - Self.viewSlope * aspect * 1.1 * sin(yaw)
        let furthest = min(atEdge > 0.01 ? depth / atEdge : .infinity,
                           depth * cos(yaw) + (depth * tan(yaw) + halfWidth) * sin(yaw))
        let height = furthest * 1.05 * (tan(half + pitch) + tan(half - pitch))
        return Int(((height / glyphAspect + 36) / 60).rounded(.up))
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

    private static func link(_ vertex: String, _ fragment: String) throws -> GLuint {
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
