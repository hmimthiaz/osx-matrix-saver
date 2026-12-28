import CSystem
import Foundation
import WinSDK

// How Windows starts a screensaver: /s shows it, /p and the number of a window draws inside that window, and /c, or
// nothing at all, opens the options.
enum WindowsCall {
    case show, preview(HWND), options

    // Nil if a person started the program with its usual options.
    init?(_ arguments: [String]) {
        let parts = arguments.dropFirst().flatMap { $0.split(separator: ":") }.map { $0.lowercased() }
        switch parts.first {
        case "/s": self = .show
        case "/c", "--options": self = .options
        case "/p":
            guard parts.count == 2, let parent = UInt(parts[1]).flatMap({ HWND(bitPattern: $0) }), IsWindow(parent) else { return nil }
            self = .preview(parent)
        case nil where arguments.first?.lowercased().hasSuffix(".scr") == true: self = .options
        default: return nil
        }
    }
}

// CodeRain drawing inside a window of its own or of another program, with the characters of a small picture.
final class SmallPicture {
    private let parent: HWND, window: OpaquePointer, context: OpaquePointer
    private let width: Int32, height: Int32, scale: Double
    private var renderer: Renderer?
    private var last = SDL_GetTicksNS()

    init(inside parent: HWND, scale: Double, make: () throws -> Renderer) throws {
        // A window can only go inside one that treats scaling the same way.
        SetThreadDpiAwarenessContext(GetWindowDpiAwarenessContext(parent))
        var area = RECT()
        guard GetClientRect(parent, &area), area.right > 0, area.bottom > 0 else { throw Failure("The preview has no size") }
        guard let window = SDL_CreateWindow("CodeRain", area.right, area.bottom, 0x1A) else {   // OpenGL, hidden, no border
            throw Failure("Cannot open a window: \(String(cString: SDL_GetError()))")
        }
        guard let context = SDL_GL_CreateContext(window) else {
            throw Failure("OpenGL ES 3.0 is not available: \(String(cString: SDL_GetError()))")
        }
        guard let handle = SDL_GetPointerProperty(SDL_GetWindowProperties(window), SDL_PROP_WINDOW_WIN32_HWND_POINTER, nil) else {
            throw Failure("Cannot find the window")
        }
        (self.parent, self.window, self.context) = (parent, window, context)
        (width, height, self.scale) = (area.right, area.bottom, scale)
        renderer = try make()
        renderer?.isSmall = true

        let own = handle.assumingMemoryBound(to: HWND__.self)
        SetWindowLongPtrW(own, GWL_STYLE, LONG_PTR(WS_CHILD | WS_VISIBLE | WS_DISABLED))   // clicks are not for the picture
        guard SetParent(own, parent) != nil else { throw Failure("Cannot draw inside the preview: \(GetLastError())") }
        SetWindowPos(own, nil, 0, 0, width, height, UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW))
    }

    deinit {
        renderer = nil   // while its context is still there
        SDL_GL_DestroyContext(context)
        SDL_DestroyWindow(window)
    }

    func change(to settings: Settings) { renderer?.settings = settings }

    // Draws the next frame and waits a little. False once the window has closed.
    func draw() -> Bool {
        guard IsWindow(parent) else { return false }
        let now = SDL_GetTicksNS()
        renderer?.draw(elapsed: Double(now - last) / 1e9, width: Int(width), height: Int(height), scale: scale)
        last = now
        guard SDL_GL_SwapWindow(window) else { return false }
        let spent = SDL_GetTicksNS() - now
        if spent < 33_000_000 { SDL_DelayNS(33_000_000 - spent) }
        return true
    }
}

// The little screen in the screensaver settings of Windows. It belongs to another program, which can close it at any time.
func fly(inside parent: HWND, make: () throws -> Renderer) throws {
    let picture = try SmallPicture(inside: parent, scale: Double(GetDpiForWindow(parent)) / 96, make: make)
    while picture.draw() {
        var event = SDL_Event()
        while SDL_PollEvent(&event) {
            let kind = SDL_EventType(rawValue: .init(event.type))
            if kind == SDL_EVENT_QUIT || kind == SDL_EVENT_WINDOW_CLOSE_REQUESTED { return }
        }
    }
}
