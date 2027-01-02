import Foundation
#if os(Windows)
import FoundationNetworking
#endif

// Looks for a newer release, at most once a day, as src/Updates.swift does on the Mac. It never downloads or installs one.
enum Updates {
    // Released copies keep using this address, so it must go on working.
    private static let list = "https://raw.githubusercontent.com/hmimthiaz/osx-matrix-saver/main/versions.json"

    #if os(Windows)
    private static let system = "windows"
    #else
    private static let system = "linux"
    #endif
    private static let day = 86_400.0
    private static let checkedKey = "checked", newestKey = "newest", announcedKey = "announced"

    // Apart from the settings, as the options window replaces that whole file.
    private static var file: URL { Settings.folder.appendingPathComponent("coderain/updates.json") }
    private static var saved: [String: Any] { (try? Data(contentsOf: file)).flatMap(Settings.parse) ?? [:] }

    // The newest version, if it is newer than this one.
    static var available: String? {
        guard let newest = saved[newestKey] as? String, let new = numbers(in: newest),
              let old = numbers(in: version), old.lexicographicallyPrecedes(new) else { return nil }
        return newest
    }

    // The version to announce on screen, at most once a day.
    static func takeAnnouncement() -> String? {
        guard let version = available, isDue(announcedKey) else { return nil }
        save(Date().timeIntervalSince1970, as: announcedKey)
        return version
    }

    // Waits for the answer. Every failure is silent.
    static func check() {
        guard isDue(checkedKey) else { return }
        save(Date().timeIntervalSince1970, as: checkedKey)
        guard let newest = Settings.parse(download())?[system] as? String, numbers(in: newest) != nil else { return }
        save(newest, as: newestKey)
    }

    #if os(Windows)
    private static func download() -> Data {
        let session = URLSession(configuration: .ephemeral), finished = DispatchSemaphore(value: 0)
        var answer = Data()
        session.dataTask(with: URLRequest(url: URL(string: list)!, timeoutInterval: 10)) { data, response, _ in
            if let data = data, (response as? HTTPURLResponse)?.statusCode == 200 { answer = data }
            finished.signal()
        }.resume()
        finished.wait()
        session.finishTasksAndInvalidate()
        return answer
    }
    #else
    // Python is already needed for the options. A network library would add more to install.
    private static func download() -> Data {
        let python = Process(), output = Pipe()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        // -I, or Python would also run files named like its own from the current folder.
        python.arguments = ["-I", "-c", """
            import sys, urllib.request
            sys.stdout.buffer.write(urllib.request.urlopen(sys.argv[1], timeout=10).read(10_000))
            """, list]
        python.standardInput = FileHandle.nullDevice
        python.standardOutput = output
        python.standardError = FileHandle.nullDevice
        guard (try? python.run()) != nil else { return Data() }
        return output.fileHandleForReading.readDataToEndOfFile()
    }
    #endif

    // The text comes from the internet and is shown on screen, so only plain versions such as 2.1.0 are accepted.
    private static func numbers(in version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ (1...4).contains($0.count) && $0.allSatisfy(("0"..."9").contains) }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    // A time in the future means the clock was changed, so that counts as due too.
    private static func isDue(_ key: String) -> Bool {
        abs(Date().timeIntervalSince1970 - ((saved[key] as? NSNumber)?.doubleValue ?? 0)) >= day
    }

    private static func save(_ value: Any, as key: String) {
        let all = saved.merging([key: value]) { $1 }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONSerialization.data(withJSONObject: all, options: .sortedKeys).write(to: file, options: .atomic)
    }
}
