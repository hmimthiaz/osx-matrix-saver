import CSystem
import Foundation

func check(_ worked: Bool, _ what: String) throws {
    if !worked { throw Failure("\(what): \(String(cString: SDL_GetError()))") }
}

// A window with its own OpenGL context and its own flight, as each screen has on the Mac.
final class Screen {
    let window: OpaquePointer
    private let context: OpaquePointer
    private var renderer: Renderer?

    // Covers a whole display, or without one opens a window that can be moved.
    // Waiting for more than one display in turn would slow them all down, so only one `keepsTime`.
    init(covering display: SDL_DisplayID?, keepsTime: Bool, make: () throws -> Renderer) throws {
        let properties = SDL_CreateProperties()
        defer { SDL_DestroyProperties(properties) }
        var bounds = SDL_Rect(x: 0, y: 0, w: 1280, h: 720)
        if let display = display { try check(SDL_GetDisplayBounds(display, &bounds), "Cannot find a display") }
        SDL_SetStringProperty(properties, SDL_PROP_WINDOW_CREATE_TITLE_STRING, "CodeRain")
        SDL_SetNumberProperty(properties, SDL_PROP_WINDOW_CREATE_WIDTH_NUMBER, Int64(bounds.w))
        SDL_SetNumberProperty(properties, SDL_PROP_WINDOW_CREATE_HEIGHT_NUMBER, Int64(bounds.h))
        SDL_SetBooleanProperty(properties, SDL_PROP_WINDOW_CREATE_OPENGL_BOOLEAN, true)
        SDL_SetBooleanProperty(properties, SDL_PROP_WINDOW_CREATE_HIGH_PIXEL_DENSITY_BOOLEAN, true)
        if let display = display {
            let centred = Int64(SDL_WINDOWPOS_CENTERED_MASK | display)   // this is how SDL picks a display
            SDL_SetNumberProperty(properties, SDL_PROP_WINDOW_CREATE_X_NUMBER, centred)
            SDL_SetNumberProperty(properties, SDL_PROP_WINDOW_CREATE_Y_NUMBER, centred)
            SDL_SetBooleanProperty(properties, SDL_PROP_WINDOW_CREATE_FULLSCREEN_BOOLEAN, true)
        } else {
            SDL_SetBooleanProperty(properties, SDL_PROP_WINDOW_CREATE_RESIZABLE_BOOLEAN, true)
        }
        guard let window = SDL_CreateWindowWithProperties(properties) else {
            throw Failure("Cannot open a window: \(String(cString: SDL_GetError()))")
        }
        guard let context = SDL_GL_CreateContext(window) else {
            let reason = String(cString: SDL_GetError())
            SDL_DestroyWindow(window)
            throw Failure("OpenGL ES 3.0 is not available: \(reason)")
        }
        self.window = window
        self.context = context
        SDL_GL_SetSwapInterval(keepsTime ? 1 : 0)
        renderer = try make()
        // SDL counts down the desktop, and the bullet's line up it.
        if display != nil {
            renderer?.desktopFrame = CGRect(x: Double(bounds.x), y: -Double(bounds.y + bounds.h), width: Double(bounds.w), height: Double(bounds.h))
        }
    }

    deinit {
        SDL_GL_MakeCurrent(window, context)
        renderer = nil   // while its context is still there
        SDL_GL_DestroyContext(context)
        SDL_DestroyWindow(window)
    }

    static func introduce(_ screens: [Screen]) {
        for screen in screens { screen.renderer?.others = screens.filter { $0 !== screen }.compactMap { Unowned($0.renderer) } }
    }

    func draw(elapsed: Double) throws {
        var width: Int32 = 0, height: Int32 = 0
        SDL_GetWindowSizeInPixels(window, &width, &height)
        let scale = Double(SDL_GetWindowDisplayScale(window))   // 0 if its display has just gone
        guard width > 0, height > 0, scale > 0 else { return }
        try check(SDL_GL_MakeCurrent(window, context), "Cannot draw on a display")
        renderer?.draw(elapsed: elapsed, width: Int(width), height: Int(height), scale: scale)
        try check(SDL_GL_SwapWindow(window), "Cannot show the picture")
    }
}

// Screens know each other, but do not keep each other.
struct Unowned {
    unowned let renderer: Renderer
    init?(_ renderer: Renderer?) {
        guard let renderer = renderer else { return nil }
        self.renderer = renderer
    }
}

// Flies until there is a reason to stop.
func fly(inWindow: Bool, make: () throws -> Renderer) throws {
    while try flyOnce(inWindow: inWindow, make: make) == .displaysChanged {}
}

// In nanoseconds. A little shorter than at 60 frames a second, so as not to miss a display that keeps time.
private let shortestFrame: UInt64 = 13_300_000

private enum Ending { case stopped, displaysChanged }

private func flyOnce(inWindow: Bool, make: () throws -> Renderer) throws -> Ending {
    var displays: [SDL_DisplayID?] = [nil]
    if !inWindow {
        // Any change from here on starts again, even one while the windows open.
        SDL_FlushEvents(Uint32(SDL_EVENT_DISPLAY_ADDED.rawValue), Uint32(SDL_EVENT_DISPLAY_MOVED.rawValue))
        var count: Int32 = 0
        guard let list = SDL_GetDisplays(&count), count > 0 else { throw Failure("There is no display") }
        displays = (0..<Int(count)).map { list[$0] }
        SDL_free(list)
        SDL_HideCursor()
    }
    var screens: [Screen] = []
    for display in displays { screens.append(try Screen(covering: display, keepsTime: screens.isEmpty, make: make)) }
    Screen.introduce(screens)

    let begun = SDL_GetTicksNS()
    var last = begun, moved: Float = 0
    while true {
        var event = SDL_Event()
        while SDL_PollEvent(&event) {
            switch SDL_EventType(rawValue: .init(event.type)) {   // signed on Windows only
            case SDL_EVENT_QUIT, SDL_EVENT_WINDOW_CLOSE_REQUESTED: return .stopped
            case SDL_EVENT_KEY_DOWN where !event.key.repeat: return .stopped
            case SDL_EVENT_MOUSE_BUTTON_DOWN, SDL_EVENT_MOUSE_WHEEL, SDL_EVENT_FINGER_DOWN:
                if !inWindow { return .stopped }
            case SDL_EVENT_MOUSE_MOTION:
                // Opening the windows can look like a movement, and a knock on the desk is not one.
                guard !inWindow, SDL_GetTicksNS() - begun > 1_000_000_000 else { break }
                moved += abs(event.motion.xrel) + abs(event.motion.yrel)
                if moved > 10 { return .stopped }
            case SDL_EVENT_DISPLAY_ADDED, SDL_EVENT_DISPLAY_REMOVED, SDL_EVENT_DISPLAY_MOVED:
                if !inWindow { return .displaysChanged }
            default: break
            }
        }
        let now = SDL_GetTicksNS()
        for screen in screens { try screen.draw(elapsed: Double(now - last) / 1e9) }
        last = now
        // Not every desktop makes a program wait for the display, above all with several of them.
        let spent = SDL_GetTicksNS() - now
        if spent < shortestFrame { SDL_DelayNS(shortestFrame - spent) }
    }
}
