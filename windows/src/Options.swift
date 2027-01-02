import CSystem
import Foundation
import WinSDK

private func wide(_ text: String) -> [WCHAR] { Array(text.utf16) + [0] }

// The options, laid out like those of the Mac version. Everything is a control of Windows itself, so the keyboard and
// screen readers work.
final class OptionsWindow {
    private struct Slider {
        let title: String, value: WritableKeyPath<Settings, Double>, range: ClosedRange<Double>, low: String, high: String
    }

    private static let sliders = [
        Slider(title: "Character size", value: \.cellWidth, range: Settings.cellWidthRange, low: "Small", high: "Large"),
        Slider(title: "Camera speed", value: \.flySpeed, range: Settings.flySpeedRange, low: "Still", high: "Fast"),
        Slider(title: "Rain speed", value: \.rainSpeed, range: Settings.rainSpeedRange, low: "Slow", high: "Fast"),
        Slider(title: "Hue", value: \.hue, range: Settings.unitRange, low: "", high: ""),
        Slider(title: "Colour strength", value: \.saturation, range: Settings.unitRange, low: "White", high: "Full"),
    ]
    private static let colours: [(name: String, hue: Double, saturation: Double)] = [
        ("Green", Settings().hue, Settings().saturation),
        ("Cyan", 0.50, 0.9), ("Blue", 0.60, 0.8), ("Purple", 0.77, 0.7),
        ("Pink", 0.90, 0.7), ("Red", 0.0, 0.9), ("Amber", 0.09, 0.9), ("White", 0.38, 0.0),
    ]
    private static let choices = Settings.Surprises.allCases

    // The numbers of the controls. Windows itself uses 1 and 2 for Enter and Escape.
    private enum ID { static let ok = 1, cancel = 2, slider = 100, colour = 120, surprise = 130, greets = 140, restore = 141, maker = 142, code = 143,
        announces = 144, dot = 145, newVersion = 146, howTo = 147 }
    private static let width = 480.0, height = 692.0, noteHeight = 28.0   // the note about a new version is not always there
    private static var current: OptionsWindow?   // Windows calls a plain function, which has to find its way back

    private let window: HWND
    private let scale: Double
    private var controls: [Int: HWND] = [:]
    private var picture: SmallPicture?
    private var settings = Settings(Settings.saved)
    private var isDone = false
    private var newVersion = Updates.available
    private var isNoteShown = false
    private var creditsTop = 0.0
    private var outerSize = SIZE()

    static func show(make: () throws -> Renderer) throws {
        let options = try OptionsWindow(make: make)
        current = options
        defer {
            options.picture = nil
            current = nil
            DestroyWindow(options.window)
        }
        options.fill()
        if options.settings.announcesUpdates { options.lookForUpdate() }
        ShowWindow(options.window, SW_SHOW)
        SetForegroundWindow(options.window)
        while !options.isDone {
            var message = MSG()
            while PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) {
                if message.message == UINT(WM_QUIT) { return }
                if !IsDialogMessageW(options.window, &message) {   // Tab, Enter, Escape and the arrow keys
                    TranslateMessage(&message)
                    DispatchMessageW(&message)
                }
            }
            SDL_FlushEvents(0, 0xFFFF)   // nobody reads these here
            if options.picture?.draw() != true { SDL_Delay(15) }
        }
    }

    private init(make: () throws -> Renderer) throws {
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -2))   // Windows scales it on displays unlike the main one
        var common = INITCOMMONCONTROLSEX(dwSize: DWORD(MemoryLayout<INITCOMMONCONTROLSEX>.size), dwICC: 0x80FF)   // all the usual ones, and links
        guard InitCommonControlsEx(&common) else { throw Failure("Cannot prepare the options") }

        let style = DWORD(WS_CAPTION | WS_SYSMENU | WS_CLIPCHILDREN), name = wide("CodeRainOptions"), instance = GetModuleHandleW(nil)
        name.withUnsafeBufferPointer { name in
            var kind = WNDCLASSEXW()
            kind.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
            kind.lpfnWndProc = { OptionsWindow.receive($0, $1, $2, $3) }
            kind.hInstance = instance
            kind.hIcon = LoadIconW(instance, UnsafePointer<WCHAR>(bitPattern: 1))   // from build.ps1
            kind.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))   // the arrow
            kind.hbrBackground = GetSysColorBrush(Int32(COLOR_3DFACE))
            kind.lpszClassName = name.baseAddress
            RegisterClassExW(&kind)
        }

        // As large as the scaling of Windows asks for, unless that would not fit on the screen.
        let dpi = GetDpiForSystem()
        var work = RECT(), border = RECT()
        SystemParametersInfoW(UINT(SPI_GETWORKAREA), 0, &work, 0)
        AdjustWindowRectExForDpi(&border, style, false, 0, dpi)
        let room = Double(work.bottom - work.top - (border.bottom - border.top))
        scale = min(Double(dpi) / 96, room / (Self.height + Self.noteHeight))
        let outerWidth = Int32(Self.width * scale) + border.right - border.left
        let outerHeight = Int32(Self.height * scale) + border.bottom - border.top
        let tallest = outerHeight + Int32(Self.noteHeight * scale)
        outerSize = SIZE(cx: outerWidth, cy: outerHeight)
        guard let window = CreateWindowExW(0, name, wide("CodeRain Options"), style,
                                           work.left + (work.right - work.left - outerWidth) / 2, work.top + (work.bottom - work.top - tallest) / 2,
                                           outerWidth, outerHeight, nil, nil, instance, nil) else { throw Failure("Cannot open the options: \(GetLastError())") }
        self.window = window
        let screen = try addControls()
        picture = try? SmallPicture(inside: screen, scale: scale, make: make)   // the options still work without it
    }

    // MARK: Controls

    // Returns the one the live picture goes into.
    private func addControls() throws -> HWND {
        let usual = font(12), small = font(11)
        let button = "BUTTON", text = "STATIC", tab = WS_TABSTOP, group = WS_GROUP
        let screen = try add(text, "", 0, x: 20, y: 20, width: 440, height: 220, usual)
        var y = 254.0
        func label(_ title: String) throws { try add(text, title, SS_RIGHT | SS_CENTERIMAGE, x: 20, y: y, width: 110, height: 24, usual) }
        func slider(_ index: Int) throws {
            let slider = Self.sliders[index]
            try add(text, slider.low, SS_RIGHT | SS_CENTERIMAGE, x: 140, y: y, width: 36, height: 24, small)
            try add(text, slider.high, SS_CENTERIMAGE, x: 424, y: y, width: 36, height: 24, small)
            try label(slider.title)   // last, as screen readers use the text before a control
            try add("msctls_trackbar32", slider.title, tab | group | 0x10, id: ID.slider + index, x: 186, y: y, width: 228, height: 24, usual)   // no ticks
            y += 38
        }
        for index in 0..<3 { try slider(index) }

        try label("Colour")
        for (index, colour) in Self.colours.enumerated() {
            let swatch = try add(button, colour.name, tab | group | BS_OWNERDRAW, id: ID.colour + index, x: 138 + Double(index) * 32, y: y - 1, width: 26, height: 26, usual)
            addTip(colour.name, to: swatch)
        }
        y += 38
        for index in 3..<5 { try slider(index) }

        try label("Surprises")
        for (index, choice) in Self.choices.enumerated() {
            let first = index == 0 ? group | tab : 0
            let part = try add(button, choice.rawValue.capitalized, first | BS_AUTORADIOBUTTON | BS_PUSHLIKE, id: ID.surprise + index,
                               x: 140 + Double(index) * 320 / 3, y: y, width: 320 / 3, height: 24, usual)
            addTip("Exploding boxes and golden balls, typed messages and the time", to: part)
        }
        y += 38
        let greets = try add(button, "Greet me by name", tab | group | BS_AUTOCHECKBOX, id: ID.greets, x: 140, y: y, width: 200, height: 24, usual)
        addTip("Some typed messages use your first name, even while the screen is locked", to: greets)
        y += 38
        let announces = try add(button, "Tell me about new versions", tab | group | BS_AUTOCHECKBOX, id: ID.announces, x: 140, y: y, width: 240, height: 24, usual)
        addTip("Checks GitHub at most once a day. Nothing is downloaded or installed", to: announces)
        y += 44

        try add(button, "Restore Defaults", tab | group, id: ID.restore, x: 20, y: y, width: 120, height: 28, usual)
        try add(button, "Cancel", tab | group, id: ID.cancel, x: 280, y: y, width: 85, height: 28, usual)
        try add(button, "OK", tab | group | BS_DEFPUSHBUTTON, id: ID.ok, x: 375, y: y, width: 85, height: 28, usual)
        y += 42
        try add(text, "", SS_ETCHEDHORZ, x: 20, y: y, width: 440, height: 2, usual)
        y += 14
        try add(text, "\u{25CF}", 0, id: ID.dot, x: 20, y: y, width: 12, height: 20, small)
        try add(text, "", 0, id: ID.newVersion, x: 34, y: y, width: 280, height: 20, usual)
        try add("SysLink", "<a>How to update</a>", tab | group | 0x20, id: ID.howTo, x: 340, y: y, width: 120, height: 20, usual)
        for id in [ID.dot, ID.newVersion, ID.howTo] { ShowWindow(controls[id], SW_HIDE) }
        creditsTop = y
        try add("SysLink", "CodeRain \(version) by <a>Imthiaz Rafiq</a>", tab | group, id: ID.maker, x: 20, y: y, width: 260, height: 18, small)
        try add("SysLink", "<a>View on GitHub</a>", tab | group | 0x20, id: ID.code, x: 340, y: y, width: 120, height: 18, small)   // to the right
        return screen
    }

    @discardableResult
    private func add(_ kind: String, _ title: String, _ style: Int32, id: Int = 0, x: Double, y: Double, width: Double, height: Double,
                     _ font: HFONT?) throws -> HWND {
        guard let control = CreateWindowExW(0, wide(kind), wide(title), DWORD(WS_CHILD | WS_VISIBLE | style), pixels(x), pixels(y), pixels(width), pixels(height),
                                            window, HMENU(bitPattern: id), GetModuleHandleW(nil), nil) else {
            throw Failure("Cannot add \(title.isEmpty ? kind : title) to the options: \(GetLastError())")
        }
        SendMessageW(control, UINT(WM_SETFONT), WPARAM(UInt(bitPattern: font)), 0)
        if id != 0 { controls[id] = control }
        return control
    }

    private func pixels(_ value: Double) -> Int32 { Int32((value * scale).rounded()) }

    private func font(_ size: Double) -> HFONT? {
        CreateFontW(-Int32((size * scale).rounded()), 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 5, 0, wide("Segoe UI"))   // normal weight, smooth
    }

    private func addTip(_ text: String, to control: HWND) {
        guard let tip = CreateWindowExW(0, wide("tooltips_class32"), nil, DWORD(0x3), 0, 0, 0, 0, window, nil, GetModuleHandleW(nil), nil) else { return }
        var words = wide(text)
        words.withUnsafeMutableBufferPointer { words in
            var tool = TTTOOLINFOW()
            tool.cbSize = UINT(MemoryLayout<TTTOOLINFOW>.size)
            tool.uFlags = 0x11   // for a whole control, which it watches by itself
            tool.hwnd = window
            tool.uId = UINT_PTR(UInt(bitPattern: control))
            tool.lpszText = words.baseAddress
            withUnsafeMutablePointer(to: &tool) { _ = SendMessageW(tip, 0x432, 0, LPARAM(Int(bitPattern: $0))) }   // TTM_ADDTOOLW
        }
    }

    // MARK: What happens

    private static func receive(_ window: HWND?, _ message: UINT, _ w: WPARAM, _ l: LPARAM) -> LRESULT {
        guard let options = current, window == options.window else { return DefWindowProcW(window, message, w, l) }
        switch Int32(message) {
        case WM_CLOSE: options.isDone = true
        case WM_COMMAND where w >> 16 == 0: options.press(Int(w & 0xFFFF))   // a click
        case WM_HSCROLL: options.slide(HWND(bitPattern: Int(l)))
        case WM_NOTIFY:
            guard let note = UnsafePointer<NMHDR>(bitPattern: Int(l))?.pointee else { break }
            let kind = Int32(bitPattern: note.code)
            if kind == -2 || kind == -4 { options.press(Int(note.idFrom)) }   // a click, or Enter
        case WM_DRAWITEM:
            guard let item = UnsafePointer<DRAWITEMSTRUCT>(bitPattern: Int(l))?.pointee else { break }
            options.drawSwatch(item)
            return 1
        case WM_CTLCOLORSTATIC where HWND(bitPattern: Int(l)) == options.controls[ID.dot]:
            SetTextColor(HDC(bitPattern: UInt(w)), 0x58D130)   // the same green as on the Mac, from blue to red
            SetBkMode(HDC(bitPattern: UInt(w)), 1)   // see-through
            return LRESULT(Int(bitPattern: GetSysColorBrush(Int32(COLOR_3DFACE))))
        case WM_APP:   // from lookForUpdate
            options.newVersion = Updates.available
            options.showState()
        default: return DefWindowProcW(window, message, w, l)
        }
        return 0
    }

    private func press(_ id: Int) {
        switch id {
        case ID.ok: save()
        case ID.cancel: isDone = true
        case ID.restore:
            settings = Settings()
            fill()
        case ID.greets:
            settings.greetsByName = SendMessageW(controls[id], UINT(BM_GETCHECK), 0, 0) == 1
            showState()
        case ID.announces:
            settings.announcesUpdates = SendMessageW(controls[id], UINT(BM_GETCHECK), 0, 0) == 1
            showState()
        case ID.howTo: open("https://github.com/hmimthiaz/osx-matrix-saver#windows")
        case ID.maker: open("https://www.imthi.com/")
        case ID.code: open("https://github.com/hmimthiaz/osx-matrix-saver")
        case ID.colour..<ID.colour + Self.colours.count:
            let colour = Self.colours[id - ID.colour]
            (settings.hue, settings.saturation) = (colour.hue, colour.saturation)
            fill()
        case ID.surprise..<ID.surprise + Self.choices.count:
            settings.surprises = Self.choices[id - ID.surprise]
            showState()
        default: break
        }
    }

    private func slide(_ control: HWND?) {
        guard let index = Self.sliders.indices.first(where: { controls[ID.slider + $0] == control }) else { return }
        let slider = Self.sliders[index], part = Double(SendMessageW(control, 0x400, 0, 0)) / 100   // TBM_GETPOS, from 0 to 100
        settings[keyPath: slider.value] = slider.range.lowerBound + part * (slider.range.upperBound - slider.range.lowerBound)
        showState()
    }

    // Shows the settings in the controls.
    private func fill() {
        for (index, slider) in Self.sliders.enumerated() {
            let part = (settings[keyPath: slider.value] - slider.range.lowerBound) / (slider.range.upperBound - slider.range.lowerBound)
            SendMessageW(controls[ID.slider + index], 0x405, 1, LPARAM((part * 100).rounded()))   // TBM_SETPOS
        }
        for (index, choice) in Self.choices.enumerated() {
            SendMessageW(controls[ID.surprise + index], UINT(BM_SETCHECK), choice == settings.surprises ? 1 : 0, 0)
        }
        SendMessageW(controls[ID.greets], UINT(BM_SETCHECK), settings.greetsByName ? 1 : 0, 0)
        SendMessageW(controls[ID.announces], UINT(BM_SETCHECK), settings.announcesUpdates ? 1 : 0, 0)
        showState()
    }

    private func showState() {
        for index in Self.colours.indices { InvalidateRect(controls[ID.colour + index], nil, false) }
        EnableWindow(controls[ID.greets], settings.surprises != .off)
        picture?.change(to: settings)
        showNote()
    }

    // Asks in the background, so that the window opens at once. Only the window's own thread may change it.
    private func lookForUpdate() {
        let target = Int(bitPattern: window)
        Thread.detachNewThread {
            Updates.check()
            PostMessageW(HWND(bitPattern: target), UINT(WM_APP), 0, 0)
        }
    }

    // The window grows to make room for the note.
    private func showNote() {
        let isShown = settings.announcesUpdates && newVersion != nil
        guard isShown != isNoteShown else { return }
        isNoteShown = isShown
        SetWindowTextW(controls[ID.newVersion], wide("Version \(newVersion ?? "") is available"))
        for id in [ID.dot, ID.newVersion, ID.howTo] { ShowWindow(controls[id], isShown ? SW_SHOW : SW_HIDE) }
        let extra = isShown ? Self.noteHeight : 0
        for (id, x) in [(ID.maker, 20.0), (ID.code, 340.0)] {
            SetWindowPos(controls[id], nil, pixels(x), pixels(creditsTop + extra), 0, 0, UINT(SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE))
        }
        SetWindowPos(window, nil, 0, 0, outerSize.cx, outerSize.cy + pixels(extra), UINT(SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE))
    }

    private func open(_ address: String) { ShellExecuteW(window, wide("open"), wide(address), nil, nil, SW_SHOWNORMAL) }

    private func save() {
        do {
            let file = Settings.folder.appendingPathComponent("coderain/settings.json")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let all = Settings.saved.merging(settings.values) { $1 }
            try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]).write(to: file, options: .atomic)
            isDone = true
        } catch {
            MessageBoxW(window, wide("The options could not be saved.\n\n\(error.localizedDescription)"), wide("CodeRain"), UINT(MB_ICONERROR))
        }
    }

    // A circle of colour. It is drawn four times too large and then shrunk, for smooth edges.
    private func drawSwatch(_ item: DRAWITEMSTRUCT) {
        let index = Int(item.CtlID) - ID.colour
        guard Self.colours.indices.contains(index) else { return }
        let colour = Self.colours[index], isChosen = settings.hue == colour.hue && settings.saturation == colour.saturation
        var shown = Settings()
        (shown.hue, shown.saturation) = (colour.hue, colour.saturation)
        let parts = shown.trail, side = item.rcItem.right, large = side * 4
        func number(_ part: Float) -> DWORD { DWORD((part * 255).rounded()) }

        let memory = CreateCompatibleDC(item.hDC), bitmap = CreateCompatibleBitmap(item.hDC, large, large)
        let line = Int32((isChosen ? 3 : 1) * 4 * scale)
        let brush = CreateSolidBrush(number(parts.x) | number(parts.y) << 8 | number(parts.z) << 16)
        let pen = CreatePen(PS_SOLID, line, GetSysColor(Int32(isChosen ? COLOR_WINDOWTEXT : COLOR_3DSHADOW)))
        let oldBitmap = SelectObject(memory, bitmap), oldBrush = SelectObject(memory, brush), oldPen = SelectObject(memory, pen)
        var all = RECT(left: 0, top: 0, right: large, bottom: large)
        FillRect(memory, &all, GetSysColorBrush(Int32(COLOR_3DFACE)))
        let edge = Int32(8 * scale)
        Ellipse(memory, edge, edge, large - edge, large - edge)
        SetStretchBltMode(item.hDC, HALFTONE)
        StretchBlt(item.hDC, 0, 0, side, side, memory, 0, 0, large, large, DWORD(SRCCOPY))
        SelectObject(memory, oldBitmap)
        SelectObject(memory, oldBrush)
        SelectObject(memory, oldPen)
        DeleteObject(bitmap)
        DeleteObject(brush)
        DeleteObject(pen)
        DeleteDC(memory)
        if item.itemState & UINT(ODS_FOCUS) != 0 {
            var area = item.rcItem
            DrawFocusRect(item.hDC, &area)
        }
    }
}
