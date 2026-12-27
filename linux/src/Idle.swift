import CSystem
import Foundation

private var shouldStop: sig_atomic_t = 0

// Waits in the background and starts CodeRain when the computer has been left alone. It never locks
// the screen, and gets out of the way when the desktop turns the screen off. Only GNOME for now.
enum Idle {
    static let usualWait = 120.0   // GNOME turns the screen off after 300 seconds, unless changed
    private static let name = "io.github.hmimthiaz.CodeRain"
    private static var program: URL { URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath() }

    static func watch(wait: Double) throws {
        signal(SIGHUP, SIG_IGN)   // goes on when the terminal it was started from closes
        for reason in [SIGTERM, SIGINT] { signal(reason) { _ in shouldStop = 1 } }
        let bus = try Bus()
        guard idleTime(bus) != nil else { throw Failure("This desktop does not say how long it has been idle. Only GNOME is supported so far.") }
        guard bus.take(name) else { throw Failure("It is already waiting in the background") }

        var hasShown = false   // once for each time the computer is left alone
        var lastIdle = 0.0
        while shouldStop == 0, bus.isConnected {
            guard let idle = idleTime(bus) else { pause(5); continue }
            if idle < lastIdle { hasShown = false }   // someone was here in between
            lastIdle = idle
            if idle < wait {
                pause(wait - idle + 0.1)
            } else if hasShown || isScreenOff(bus) || isHeldOff(bus) {
                pause(3)
            } else {
                hasShown = true
                try show(until: { shouldStop != 0 || !bus.isConnected || isScreenOff(bus) })
            }
        }
    }

    private static func show(until isOver: () -> Bool) throws {
        let rain = Process()
        rain.executableURL = program
        try rain.run()
        while rain.isRunning, !isOver() { pause(1) }
        guard rain.isRunning else { return }
        rain.terminate()
        for _ in 0..<30 where rain.isRunning { usleep(100_000) }
        if rain.isRunning { kill(rain.processIdentifier, SIGKILL) }   // drawing can get stuck while the screen is off
    }

    private static func idleTime(_ bus: Bus) -> Double? {
        bus.ask("org.gnome.Mutter.IdleMonitor", "/org/gnome/Mutter/IdleMonitor/Core", "org.gnome.Mutter.IdleMonitor", "GetIdletime")
            .map { Double($0) / 1000 }
    }

    private static func isScreenOff(_ bus: Bus) -> Bool {
        bus.ask("org.gnome.ScreenSaver", "/org/gnome/ScreenSaver", "org.gnome.ScreenSaver", "GetActive") == 1
    }

    // Whether something asks for the screen to stay on, such as a video.
    private static func isHeldOff(_ bus: Bus) -> Bool {
        bus.ask("org.gnome.SessionManager", "/org/gnome/SessionManager", "org.gnome.SessionManager", "IsInhibited", .number(8)) == 1
    }

    // A signal ends it early.
    private static func pause(_ seconds: Double) {
        guard shouldStop == 0 else { return }
        var time = timespec(tv_sec: Int(seconds), tv_nsec: Int(seconds.truncatingRemainder(dividingBy: 1) * 1e9))
        nanosleep(&time, nil)
    }

    private static var entry: URL {
        let folder = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return folder.appendingPathComponent("autostart/coderain.desktop")
    }

    // Waits in the background from now on, and after each login.
    static func turnOn() throws {
        let bus = try Bus()
        guard idleTime(bus) != nil else { throw Failure("This desktop does not say how long it has been idle. Only GNOME is supported so far.") }
        let path = program.path
        guard !path.contains(where: { "\"`$\\%\n".contains($0) }) else { throw Failure("Move CodeRain to a folder with a simpler name first") }
        try FileManager.default.createDirectory(at: entry.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        [Desktop Entry]
        Type=Application
        Name=CodeRain
        Comment=Starts the rain when the computer is left alone
        Exec="\(path)" --idle
        NoDisplay=true

        """.write(to: entry, atomically: true, encoding: .utf8)
        if waiting(bus) == nil {
            let helper = Process()
            helper.executableURL = program
            helper.arguments = ["--idle"]
            for stream in [\Process.standardInput, \Process.standardOutput, \Process.standardError] { helper[keyPath: stream] = FileHandle.nullDevice }
            try helper.run()
        }
        print("On. The rain starts when the computer has been left alone for \(Int(usualWait / 60)) minutes.")
    }

    static func turnOff() throws {
        if FileManager.default.fileExists(atPath: entry.path) { try FileManager.default.removeItem(at: entry) }
        if let helper = waiting(try Bus()) { kill(helper, SIGTERM) }
        print("Off. The rain no longer starts by itself.")
    }

    // The process that waits in the background, if there is one.
    private static func waiting(_ bus: Bus) -> pid_t? {
        bus.ask("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetConnectionUnixProcessID", .text(name)).map { pid_t($0) }
    }
}
