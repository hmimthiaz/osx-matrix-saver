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
        case "/c": self = .options
        case "/p":
            guard parts.count == 2, let parent = UInt(parts[1]).flatMap({ HWND(bitPattern: $0) }), IsWindow(parent) else { return nil }
            self = .preview(parent)
        case nil where arguments.first?.lowercased().hasSuffix(".scr") == true: self = .options
        default: return nil
        }
    }
}

// The little picture in the screensaver settings of Windows. That window belongs to another program, which can close it
// at any time.
func fly(inside parent: HWND, make: () throws -> Renderer) throws {
    // A window can only go inside one that treats scaling the same way.
    SetThreadDpiAwarenessContext(GetWindowDpiAwarenessContext(parent))
    var area = RECT()
    guard GetClientRect(parent, &area), area.right > 0, area.bottom > 0 else { throw Failure("The preview has no size") }
    guard let window = SDL_CreateWindow("CodeRain", area.right, area.bottom, 0x1A) else {   // OpenGL, hidden, no border
        return try check(false, "Cannot open a window")
    }
    defer { SDL_DestroyWindow(window) }
    guard let context = SDL_GL_CreateContext(window) else { return try check(false, "OpenGL ES 3.0 is not available") }
    defer { SDL_GL_DestroyContext(context) }
    var renderer: Renderer? = try make()
    defer { renderer = nil }   // while its context is still there
    renderer?.isSmall = true

    guard let handle = SDL_GetPointerProperty(SDL_GetWindowProperties(window), SDL_PROP_WINDOW_WIN32_HWND_POINTER, nil) else {
        return try check(false, "Cannot find the window")
    }
    let own = handle.assumingMemoryBound(to: HWND__.self)
    SetWindowLongPtrW(own, GWL_STYLE, LONG_PTR(WS_CHILD | WS_VISIBLE))
    guard SetParent(own, parent) != nil else { throw Failure("Cannot draw inside the preview: \(GetLastError())") }
    SetWindowPos(own, nil, 0, 0, area.right, area.bottom, UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW))

    let scale = Double(GetDpiForWindow(parent)) / 96
    var last = SDL_GetTicksNS()
    while IsWindow(parent) {
        var event = SDL_Event()
        while SDL_PollEvent(&event) {
            let kind = SDL_EventType(rawValue: .init(event.type))
            if kind == SDL_EVENT_QUIT || kind == SDL_EVENT_WINDOW_CLOSE_REQUESTED { return }
        }
        let now = SDL_GetTicksNS()
        renderer?.draw(elapsed: Double(now - last) / 1e9, width: Int(area.right), height: Int(area.bottom), scale: scale)
        last = now
        guard SDL_GL_SwapWindow(window) else { return }   // it has just been closed
        let spent = SDL_GetTicksNS() - now
        if spent < 33_000_000 { SDL_DelayNS(33_000_000 - spent) }
    }
}
