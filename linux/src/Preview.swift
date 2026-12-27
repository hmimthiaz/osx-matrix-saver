import CSystem
import Foundation

// Opens the options, which are a program of their own so that the rain does not need GTK.
func openOptions() throws {
    let script = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().deletingLastPathComponent()
        .appendingPathComponent("options.py").path
    let arguments = ["python3", script].map { strdup($0) } + [nil]
    execv("/usr/bin/python3", arguments)   // this one has GTK, and another one might not
    execvp("python3", arguments)
    throw Failure("The options need Python 3")
}

// The latest settings from the options window, one line of JSON for each change.
private final class Changes {
    private let lock = NSLock()
    private var latest: Settings?
    private var hasEnded = false

    init() {
        Thread.detachNewThread { [self] in
            while let line = readLine() {
                guard let settings = Settings.parse(Data(line.utf8)).map({ Settings($0) }) else { continue }
                lock.withLock { latest = settings }
            }
            lock.withLock { hasEnded = true }
        }
    }

    // Nil once the options window has closed.
    func next() -> Settings?? {
        lock.withLock {
            defer { latest = nil }
            return hasEnded ? nil : .some(latest)
        }
    }
}

// Draws the picture in the options window: takes changes on its input and gives frames of red,
// green and blue bytes on its output, from the top row down.
func preview(on renderer: Renderer, width: Int, height: Int, scale: Int) throws {
    try drawOffScreen(width: width, height: height)
    renderer.isSmall = true
    let changes = Changes()
    var pixels = [UInt8](repeating: 0, count: width * height * 4), frame = [UInt8](repeating: 0, count: width * height * 3)
    var last = SDL_GetTicksNS()
    while let change = changes.next() {
        if let settings = change { renderer.settings = settings }
        let now = SDL_GetTicksNS()
        renderer.draw(elapsed: Double(now - last) / 1e9, width: width, height: height, scale: Double(scale))
        last = now
        glReadPixels(0, 0, GLsizei(width), GLsizei(height), GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), &pixels)
        for row in 0..<height {
            let from = (height - 1 - row) * width * 4, to = row * width * 3
            for column in 0..<width {
                for part in 0..<3 { frame[to + column * 3 + part] = pixels[from + column * 4 + part] }
            }
        }
        guard fwrite(frame, 1, frame.count, stdout) == frame.count, fflush(stdout) == 0 else { return }
        let spent = SDL_GetTicksNS() - now
        if spent < 33_000_000 { SDL_DelayNS(33_000_000 - spent) }
    }
}
