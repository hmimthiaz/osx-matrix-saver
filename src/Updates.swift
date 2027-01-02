import Foundation

// Looks for a newer release, at most once a day. It never downloads or installs one.
enum Updates {
    // Released copies keep using these addresses, so they must go on working.
    private static let list = URL(string: "https://raw.githubusercontent.com/hmimthiaz/osx-matrix-saver/main/versions.json")!
    static let instructions = URL(string: "https://github.com/hmimthiaz/osx-matrix-saver#mac")!

    private static let day = 86_400.0
    private static let checkedKey = "updateChecked", newestKey = "newestVersion", announcedKey = "updateAnnounced"

    private struct Versions: Decodable {
        let mac: String
    }

    static var installed: String {
        Bundle(for: MatrixSaverView.self).infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    // The newest version, if it is newer than this one.
    static var available: String? {
        guard let newest = Settings.store?.string(forKey: newestKey), let new = numbers(in: newest),
              let old = numbers(in: installed), old.lexicographicallyPrecedes(new) else { return nil }
        return newest
    }

    // The version to announce on screen, at most once a day.
    static func takeAnnouncement() -> String? {
        guard let version = available, isDue(announcedKey) else { return nil }
        markDone(announcedKey)
        return version
    }

    // Calls back on the main thread, and only after a new answer. Every failure is silent.
    static func check(onAnswer: @escaping () -> Void = {}) {
        guard isDue(checkedKey) else { return }
        markDone(checkedKey)
        let session = URLSession(configuration: .ephemeral)
        session.dataTask(with: URLRequest(url: list, timeoutInterval: 10)) { data, response, _ in
            guard let data = data, (response as? HTTPURLResponse)?.statusCode == 200,
                  let versions = try? JSONDecoder().decode(Versions.self, from: data),
                  numbers(in: versions.mac) != nil else { return }
            DispatchQueue.main.async {
                save(versions.mac, forKey: newestKey)
                onAnswer()
            }
        }.resume()
        session.finishTasksAndInvalidate()
    }

    // The text comes from the internet and is shown on screen, so only plain versions such as 2.1.0 are accepted.
    private static func numbers(in version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ (1...4).contains($0.count) && $0.allSatisfy(("0"..."9").contains) }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    // A time in the future means the clock was changed, so that counts as due too.
    private static func isDue(_ key: String) -> Bool {
        abs(Date().timeIntervalSince1970 - (Settings.store?.double(forKey: key) ?? 0)) >= day
    }

    private static func markDone(_ key: String) {
        save(Date().timeIntervalSince1970, forKey: key)
    }

    // Settings.store is a new object each time. Inside the screensaver, a change is lost unless the same one saves it.
    private static func save(_ value: Any, forKey key: String) {
        let store = Settings.store
        store?.set(value, forKey: key)
        store?.synchronize()
    }
}
