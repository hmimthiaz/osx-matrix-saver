// What Windows does by itself, or the Windows version does not need. These stand in for linux/src/Idle.swift and Preview.swift.
private let missing = Failure("This does not work on Windows")

enum Idle {
    static let isOn = false, isSupported = false
    static func turnOn() throws { throw missing }
    static func turnOff() throws { throw missing }
    static func watch(wait: Double?) throws { throw missing }
    static func announceRain() {}
}

func preview(on renderer: Renderer, width: Int, height: Int, scale: Int) throws { throw missing }
