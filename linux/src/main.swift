import CSystem
import Foundation

let version = "0.10.0"

// Usage: coderain [scene]                       covers every display until a key is pressed or the mouse moves
//        coderain --window [scene]              flies in a window instead
//        coderain --on, --off                  starts by itself when the computer is left alone, or no longer does
//        coderain --idle [seconds]              waits in the background, which is what --on sets up
//        coderain --options                     opens a window with the options
//        coderain --pictures <folder> [scene]   saves a few pictures without showing anything
//        coderain --speed [scene]               measures the drawing speed for 20 seconds without showing anything
// The scene is a corridor, the street, the clock, a message, what explodes, or bullets, over and over. Without it,
// everything comes at random.
func run() throws {
    var rest = Array(CommandLine.arguments.dropFirst())
    #if os(Windows)
    let call = WindowsCall(CommandLine.arguments)
    if call != nil { rest = [] }
    #endif
    let mode = rest.first?.hasPrefix("--") == true ? rest.removeFirst() : ""
    switch (mode, rest.count) {
    case ("--on", 0): return try Idle.turnOn()
    case ("--off", 0): return try Idle.turnOff()
    case ("--idle", 0): return try Idle.watch(wait: nil)
    #if !os(Windows)
    case ("--options", 0): return try openOptions()
    #endif
    case ("--updates", 0):   // for the options window on Linux
        Updates.check()
        return print(Updates.available ?? "")
    case ("--version", 0): return print("CodeRain \(version)")
    case ("--settings", 0): return try FileHandle.standardOutput.write(Settings.describe())   // for the options window
    case ("--preview", 3): break
    case ("--idle", 1):
        guard let wait = Double(rest[0]), (1...86_400).contains(wait) else { throw Failure("\(rest[0]) is not a number of seconds") }
        return try Idle.watch(wait: wait)
    default: break
    }
    var folder: URL?
    if mode == "--pictures", !rest.isEmpty { folder = URL(fileURLWithPath: rest.removeFirst()) }
    let size = mode == "--preview" ? rest.compactMap { Int($0) }.filter { (1...4000).contains($0) } : []   // width, height and scale
    if size.count == 3, rest.count == 3 { rest = [] }
    let only = rest.first.flatMap { name in Scene.all.first { $0.name == name }?.scene }
    let isKnown = ["", "--window", "--speed", "--preview"].contains(mode) || folder != nil
    guard isKnown, rest.count == (only == nil ? 0 : 1) else {
        throw Failure("Usage: coderain [--window | --speed | --pictures <folder>] [scene]\n       coderain --options | --on | --off | --idle [seconds]\nScenes: \(Scene.all.map(\.name).joined(separator: ", "))")
    }

    let isHidden = mode == "--speed" || mode == "--preview" || folder != nil
    #if os(Windows)
    SDL_SetHint(SDL_HINT_OPENGL_ES_DRIVER, "1")   // ANGLE, as not every Windows driver has OpenGL ES
    #else
    if isHidden { SDL_SetHint(SDL_HINT_VIDEO_DRIVER, "offscreen") }
    #endif
    SDL_SetHint(SDL_HINT_VIDEO_MINIMIZE_ON_FOCUS_LOSS, "0")   // the focus is only ever on one display
    SDL_SetHintWithPriority(SDL_HINT_VIDEO_ALLOW_SCREENSAVER, "1", SDL_HINT_OVERRIDE)   // or the desktop would no longer lock
    try check(SDL_Init(SDL_InitFlags(SDL_INIT_VIDEO)), "Cannot start the display")
    defer { SDL_Quit() }
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, 4)   // SDL_GL_CONTEXT_PROFILE_ES
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3)
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0)
    SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24)

    let glyphs = URL(fileURLWithPath: String(cString: SDL_GetBasePath())).appendingPathComponent("glyphs.pgm")
    func make(firstCorridor: Double) throws -> Renderer {
        let isTest = folder != nil || mode == "--speed"   // the same for everyone, whatever their options
        let renderer = try Renderer(settings: isTest ? Settings() : Settings(Settings.saved), glyphs: glyphs, firstCorridor: firstCorridor, only: only)
        if !isHidden, only == nil { renderer.takeAnnouncement = Updates.takeAnnouncement }
        return renderer
    }
    #if os(Windows)
    switch call {
    case .preview(let parent)?: return try fly(inside: parent) { try make(firstCorridor: .random(in: 5...15)) }
    case .options?: return try OptionsWindow.show { try make(firstCorridor: .random(in: 5...15)) }
    case .show?, nil: break
    }
    #endif
    if !isHidden, only == nil, Settings(Settings.saved).announcesUpdates { Thread.detachNewThread { Updates.check() } }
    if mode.isEmpty { Idle.announceRain() }
    guard isHidden else { return try fly(inWindow: mode == "--window") { try make(firstCorridor: .random(in: 5...15)) } }

    guard let window = SDL_CreateWindow("CodeRain", 1280, 720, 0xA) else { return try check(false, "Cannot open a window") }   // OpenGL, hidden
    defer { SDL_DestroyWindow(window) }
    guard let context = SDL_GL_CreateContext(window) else { return try check(false, "OpenGL ES 3.0 is not available") }
    defer { SDL_GL_DestroyContext(context) }
    if size.count == 3 { return try preview(on: make(firstCorridor: .random(in: 5...15)), width: size[0], height: size[1], scale: size[2]) }
    print("Drawing with \(String(cString: glGetString(GLenum(GL_RENDERER))))")
    if let folder = folder {
        try savePictures(with: make(firstCorridor: 3), to: folder, of: only)
    } else {
        try measureSpeed(of: make(firstCorridor: 25), in: only)
    }
}

func savePictures(with renderer: Renderer, to folder: URL, of scene: Scene?) throws {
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
func measureSpeed(of renderer: Renderer, in scene: Scene?) throws {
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
    try? FileHandle.standardError.write(contentsOf: Data("coderain: \(error)\n".utf8))   // a Windows screensaver has none
    exit(1)
}
