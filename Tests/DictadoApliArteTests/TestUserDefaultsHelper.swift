import CoreFoundation
import Foundation
import XCTest

final class EphemeralUserDefaults: UserDefaults {
    private let lock = NSLock()
    private var storage: [String: Any] = [:]

    init() {
        super.init(suiteName: nil)!
    }

    override func object(forKey defaultName: String) -> Any? {
        lock.lock()
        defer { lock.unlock() }
        return storage[defaultName]
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        lock.lock()
        defer { lock.unlock() }
        if let value {
            storage[defaultName] = value
        } else {
            storage.removeValue(forKey: defaultName)
        }
    }

    override func set(_ value: Bool, forKey defaultName: String) {
        set(value as Any?, forKey: defaultName)
    }

    override func set(_ value: Int, forKey defaultName: String) {
        set(value as Any?, forKey: defaultName)
    }

    override func set(_ value: Double, forKey defaultName: String) {
        set(value as Any?, forKey: defaultName)
    }

    override func set(_ value: Float, forKey defaultName: String) {
        set(value as Any?, forKey: defaultName)
    }

    override func set(_ url: URL?, forKey defaultName: String) {
        set(url as Any?, forKey: defaultName)
    }

    override func removeObject(forKey defaultName: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: defaultName)
    }

    override func string(forKey defaultName: String) -> String? {
        object(forKey: defaultName) as? String
    }

    override func data(forKey defaultName: String) -> Data? {
        object(forKey: defaultName) as? Data
    }

    override func bool(forKey defaultName: String) -> Bool {
        (object(forKey: defaultName) as? Bool) ?? false
    }

    override func integer(forKey defaultName: String) -> Int {
        (object(forKey: defaultName) as? Int) ?? 0
    }

    override func double(forKey defaultName: String) -> Double {
        (object(forKey: defaultName) as? Double) ?? 0
    }

    override func float(forKey defaultName: String) -> Float {
        (object(forKey: defaultName) as? Float) ?? 0
    }

    override func removePersistentDomain(forName domainName: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
    }
}

enum TestUserDefaults {
    static func makeSuite(prefix: String, tracking suites: inout [String]) throws -> UserDefaults {
        let suite = "\(prefix).\(UUID().uuidString)"
        suites.append(suite)
        return EphemeralUserDefaults()
    }

    static func cleanUp(suites: inout [String]) {
        let prefsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences", isDirectory: true)
        for suite in suites {
            let plistURL = prefsDir.appendingPathComponent("\(suite).plist")
            if FileManager.default.fileExists(atPath: plistURL.path) {
                UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
                CFPreferencesSynchronize(suite as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                try? FileManager.default.removeItem(at: plistURL)
            }
        }
        suites.removeAll()
    }
}
