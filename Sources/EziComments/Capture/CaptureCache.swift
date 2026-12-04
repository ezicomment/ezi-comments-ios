import Foundation

/// The app-private folder holding encoded screenshots, `Library/Caches/ezi-comments/`.
/// A file outlives the review window (re-authentication, the host evicted while the
/// reviewer reads the sign-in code in Mail) and is deleted after post or cancel; files left
/// behind by a crash are removed at configure once they are a day old.
struct CaptureCache: Sendable {
    /// Files older than this are removed at configure.
    static let staleAge: TimeInterval = 24 * 60 * 60

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// `Library/Caches/ezi-comments/` of the host app.
    static func standard() -> CaptureCache {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return CaptureCache(directory: caches.appendingPathComponent("ezi-comments", isDirectory: true))
    }

    func fileURL(sessionId: String) -> URL {
        directory.appendingPathComponent("\(sessionId).jpg", isDirectory: false)
    }

    /// Writes the encoded image readable after the first unlock and excluded from backup.
    /// - Throws: the file system error when the folder or file cannot be written.
    func write(_ data: Data, sessionId: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = fileURL(sessionId: sessionId)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url
    }

    /// Deletes one capture file; a missing file is not an error.
    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Removes capture files last modified more than ``staleAge`` before `now`.
    /// Returns how many were removed.
    @discardableResult
    func removeStaleFiles(now: Date = Date()) -> Int {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return 0 }
        var removed = 0
        for file in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  now.timeIntervalSince(modified) > Self.staleAge
            else { continue }
            if (try? FileManager.default.removeItem(at: file)) != nil { removed += 1 }
        }
        return removed
    }
}
