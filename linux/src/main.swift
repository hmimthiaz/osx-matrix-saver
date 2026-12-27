import CSystem
import Foundation

// Usage: rain                      flies in a window until a key is pressed or it is closed
//        rain --pictures <folder>  saves a few pictures without showing anything
//        rain --speed              measures the drawing speed for 20 seconds without showing anything
func run() throws {
    let arguments = CommandLine.arguments
    let folder = arguments.count == 3 && arguments[1] == "--pictures" ? URL(fileURLWithPath: arguments[2]) : nil
    let testsSpeed = arguments.dropFirst().elementsEqual(["--speed"])
    guard folder != nil || testsSpeed || arguments.count == 1 else {
        throw Failure("Usage: rain [--pictures <folder> | --speed]")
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
    let flags: SDL_WindowFlags = 0x2 | 0x20 | 0x2000      // OpenGL, resizable, high pixel density
    guard let window = SDL_CreateWindow("Rain", 1280, 720, flags) else { return try check(false, "Cannot open a window") }
    defer { SDL_DestroyWindow(window) }
    guard let context = SDL_GL_CreateContext(window) else { return try check(false, "OpenGL ES 3.0 is not available") }
    defer { SDL_GL_DestroyContext(context) }

    let glyphs = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        .deletingLastPathComponent().appendingPathComponent("glyphs.pgm")
    var renderer = try Renderer(settings: Settings(), glyphs: glyphs)
    print("Drawing with \(String(cString: glGetString(GLenum(GL_RENDERER))))")
    if let folder = folder { return try savePictures(with: &renderer, to: folder) }
    if testsSpeed { return try measureSpeed(of: &renderer) }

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

func savePictures(with renderer: inout Renderer, to folder: URL) throws {
    let width = 1280, height = 720
    try drawOffScreen(width: width, height: height)

    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for number in 1...4 {
        // A picture every five seconds of flight, in steps short enough to count as movement.
        for _ in 0..<20 { renderer.draw(elapsed: 0.25, width: width, height: height, scale: 1) }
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
func measureSpeed(of renderer: inout Renderer) throws {
    let width = 1920, height = 1080
    try drawOffScreen(width: width, height: height)
    for _ in 0..<30 { renderer.draw(elapsed: 0.1, width: width, height: height, scale: 1) }   // past the fade in
    glFinish()
    var times: [Double] = []
    let start = SDL_GetTicksNS()
    while SDL_GetTicksNS() - start < 20_000_000_000 {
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
    print("\(width) x \(height), \(times.count) frames: \(rounded(average)) ms each on average, "
        + "\(rounded(times[times.count * 99 / 100])) ms for the slowest 1%, \(rounded(1000 / average)) frames a second")
}

func drawOffScreen(width: Int, height: Int) throws {
    var buffer: GLuint = 0, picture: GLuint = 0
    glGenRenderbuffers(1, &picture)
    glBindRenderbuffer(GLenum(GL_RENDERBUFFER), picture)
    glRenderbufferStorage(GLenum(GL_RENDERBUFFER), GLenum(GL_RGBA8), GLsizei(width), GLsizei(height))
    glGenFramebuffers(1, &buffer)
    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), buffer)
    glFramebufferRenderbuffer(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_RENDERBUFFER), picture)
    guard glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER)) == GLenum(GL_FRAMEBUFFER_COMPLETE) else {
        throw Failure("Cannot draw off screen")
    }
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("rain: \(error)\n".utf8))
    exit(1)
}
