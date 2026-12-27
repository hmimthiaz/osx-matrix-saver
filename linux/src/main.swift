import CSystem
import Foundation

// Usage: coderain [scene]              flies in a window until a key is pressed or it is closed
//        coderain --pictures <folder> [scene]  saves a few pictures without showing anything
//        coderain --speed [scene]      measures the drawing speed for 20 seconds without showing anything
// The scene is a corridor, the street, the clock, a message, what explodes, or bullets, over and over. Without it, everything comes at random.
func run() throws {
    let arguments = CommandLine.arguments
    let mode = arguments.dropFirst().first
    let folder = mode == "--pictures" && arguments.count >= 3 ? URL(fileURLWithPath: arguments[2]) : nil
    let testsSpeed = mode == "--speed"
    let rest = arguments.dropFirst(folder != nil ? 3 : testsSpeed ? 2 : 1)
    let only = rest.first.flatMap { name in Scene.all.first { $0.name == name }?.scene }
    guard rest.count == (only == nil ? 0 : 1) else {
        let kinds = Scene.all.map(\.name).joined(separator: ", ")
        throw Failure("Usage: coderain [scene] | --pictures <folder> [scene] | --speed [scene]\nScenes: \(kinds)")
    }

    func check(_ worked: Bool, _ what: String) throws {
        if !worked { throw Failure("\(what): \(String(cString: SDL_GetError()))") }
    }
    if folder != nil || testsSpeed { SDL_SetHint(SDL_HINT_VIDEO_DRIVER, "offscreen") }
    try check(SDL_Init(SDL_InitFlags(SDL_INIT_VIDEO)), "Cannot start the display")
    defer { SDL_Quit() }
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, 4)   // SDL_GL_CONTEXT_PROFILE_ES
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3)
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0)
    SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24)
    let flags: SDL_WindowFlags = 0x2 | 0x20 | 0x2000      // OpenGL, resizable, high pixel density
    guard let window = SDL_CreateWindow("CodeRain", 1280, 720, flags) else { return try check(false, "Cannot open a window") }
    defer { SDL_DestroyWindow(window) }
    guard let context = SDL_GL_CreateContext(window) else { return try check(false, "OpenGL ES 3.0 is not available") }
    defer { SDL_GL_DestroyContext(context) }

    let glyphs = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        .deletingLastPathComponent().appendingPathComponent("glyphs.pgm")
    var renderer = try Renderer(settings: Settings(), glyphs: glyphs, firstCorridor: testsSpeed ? 25 : folder != nil ? 3 : .random(in: 5...15), only: only)
    print("Drawing with \(String(cString: glGetString(GLenum(GL_RENDERER))))")
    if let folder = folder { return try savePictures(with: &renderer, to: folder, of: only) }
    if testsSpeed { return try measureSpeed(of: &renderer, in: only) }

    SDL_GL_SetSwapInterval(1)
    var last = SDL_GetTicksNS(), counted = last, frames = 0
    while true {
        var event = SDL_Event()
        while SDL_PollEvent(&event) {
            if event.type == SDL_EVENT_QUIT.rawValue || event.type == SDL_EVENT_KEY_DOWN.rawValue { return }
        }
        var width: Int32 = 0, height: Int32 = 0
        SDL_GetWindowSizeInPixels(window, &width, &height)
        let now = SDL_GetTicksNS()
        if width > 0 && height > 0 {
            renderer.draw(elapsed: Double(now - last) / 1e9, width: Int(width), height: Int(height),
                          scale: Double(SDL_GetWindowDisplayScale(window)))
        }
        last = now
        try check(SDL_GL_SwapWindow(window), "Cannot show the picture")
        frames += 1
        if now - counted >= 5_000_000_000 {
            print("\(width) x \(height): \(Int((Double(frames) * 1e9 / Double(now - counted)).rounded())) frames a second")
            (counted, frames) = (now, 0)
        }
    }
}

func savePictures(with renderer: inout Renderer, to folder: URL, of scene: Scene?) throws {
    let width = 1280, height = 720
    try drawOffScreen(width: width, height: height)

    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    // When to take each one: the age of a clock or message, how long since an explosion or a shot, or how far past the start of a corridor in column widths.
    let marks: [Double], isShow: Bool
    switch scene {
    case .clock?: (marks, isShow) = ([1.2, 1.7, 2.5, 5, 6.6, 7.2], true)
    case .message?: (marks, isShow) = ([0.5, 1, 1.5, 2, 2.5, 3], true)
    case .box?, .ball?, .duel?, .explosions?: (marks, isShow) = ([-1, -0.1, 0.1, 0.3, 0.8, 1.6], true)
    case .bullet?, .bulletBox?, .bulletBall?, .bulletClock?, .bullets?: (marks, isShow) = ([1, 1.4, 1.8, 2.2, 3, 4], true)
    default: (marks, isShow) = ([-60, -25, 5, 30, 55, 80], false)
    }
    for (index, mark) in marks.enumerated() {
        let number = index + 1
        repeat {
            renderer.draw(elapsed: isShow ? 0.05 : 0.1, width: width, height: height, scale: 1)
        } while (isShow ? renderer.age : renderer.corridor?.passed).map { $0 < mark } ?? true
        glReadPixels(0, 0, GLsizei(width), GLsizei(height), GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), &pixels)
        let error = glGetError()
        guard error == GLenum(GL_NO_ERROR) else { throw Failure("OpenGL error \(error)") }
        var file = Data("P6\n\(width) \(height)\n255\n".utf8)
        for row in (0..<height).reversed() {
            for i in stride(from: row * width * 4, to: (row + 1) * width * 4, by: 4) { file.append(contentsOf: pixels[i..<i + 3]) }
        }
        try file.write(to: folder.appendingPathComponent("rain-\(number).ppm"))
    }
}

// Draws 1080p frames one at a time, waiting for each to finish, as fast as the graphics chip allows.
func measureSpeed(of renderer: inout Renderer, in scene: Scene?) throws {
    let isShow: Bool
    switch scene {
    case .clock?, .message?, .box?, .ball?, .duel?, .explosions?, .bullet?, .bulletBox?, .bulletBall?, .bulletClock?, .bullets?: isShow = true
    default: isShow = false
    }
    let width = 1920, height = 1080
    try drawOffScreen(width: width, height: height)
    for place in isShow ? ["during the show"] : ["open rain", "inside a corridor"] {
        // In steps too long to look smooth, up to the place to measure.
        var steps = 0
        repeat {
            renderer.draw(elapsed: 0.1, width: width, height: height, scale: 1)
            steps += 1
        } while place == "open rain" ? steps < 25 : isShow ? renderer.age.map { $0 < 1 } ?? true : renderer.corridor.map { $0.passed < 5 } ?? true
        glFinish()

        var times: [Double] = []
        let start = SDL_GetTicksNS()
        while SDL_GetTicksNS() - start < 10_000_000_000, place == "open rain" || (isShow ? renderer.age != nil : renderer.corridor.map({ $0.passed < $0.length }) ?? false) {
            let begun = SDL_GetTicksNS()
            renderer.draw(elapsed: 1.0 / 60, width: width, height: height, scale: 1)
            glFinish()
            times.append(Double(SDL_GetTicksNS() - begun) / 1e6)
        }
        let error = glGetError()
        guard error == GLenum(GL_NO_ERROR) else { throw Failure("OpenGL error \(error)") }
        times.sort()
        let average = times.reduce(0, +) / Double(times.count)
        func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }
        print("\(width) x \(height), \(place), \(times.count) frames: \(rounded(average)) ms each on average, "
            + "\(rounded(times[times.count * 99 / 100])) ms for the slowest 1%, \(rounded(1000 / average)) frames a second")
    }
}

func drawOffScreen(width: Int, height: Int) throws {
    var buffer: GLuint = 0, picture: GLuint = 0, depth: GLuint = 0
    glGenRenderbuffers(1, &picture)
    glBindRenderbuffer(GLenum(GL_RENDERBUFFER), picture)
    glRenderbufferStorage(GLenum(GL_RENDERBUFFER), GLenum(GL_RGBA8), GLsizei(width), GLsizei(height))
    glGenRenderbuffers(1, &depth)
    glBindRenderbuffer(GLenum(GL_RENDERBUFFER), depth)
    glRenderbufferStorage(GLenum(GL_RENDERBUFFER), GLenum(GL_DEPTH_COMPONENT24), GLsizei(width), GLsizei(height))
    glGenFramebuffers(1, &buffer)
    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), buffer)
    glFramebufferRenderbuffer(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_RENDERBUFFER), picture)
    glFramebufferRenderbuffer(GLenum(GL_FRAMEBUFFER), GLenum(GL_DEPTH_ATTACHMENT), GLenum(GL_RENDERBUFFER), depth)
    guard glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER)) == GLenum(GL_FRAMEBUFFER_COMPLETE) else {
        throw Failure("Cannot draw off screen")
    }
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("coderain: \(error)\n".utf8))
    exit(1)
}
