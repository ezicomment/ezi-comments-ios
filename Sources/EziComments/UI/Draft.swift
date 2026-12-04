import CoreGraphics
import Foundation

/// The comment being written: where it points (fractions of the screenshot), its text and
/// the request id every retry of this draft sends, so a replay never creates a second thread.
struct Draft: Codable, Equatable, Sendable {
    /// The pin. For a region it is the region's top-left corner, as on the web.
    var point: Fraction
    var region: RegionRect?
    var text: String = ""
    let clientRequestId: String

    init(point: Fraction, region: RegionRect? = nil, text: String = "", clientRequestId: String = UUID().uuidString.lowercased()) {
        self.point = point
        self.region = region
        self.text = text
        self.clientRequestId = clientRequestId
    }

    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasText: Bool { !trimmedText.isEmpty }
}

/// The four corners of a draft region; a selected corner moves with the next tap.
enum Corner: String, CaseIterable, Codable, Sendable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    func point(of region: RegionRect) -> Fraction {
        switch self {
        case .topLeading: return Fraction(x: region.fx, y: region.fy)
        case .topTrailing: return Fraction(x: region.fx + region.fw, y: region.fy)
        case .bottomLeading: return Fraction(x: region.fx, y: region.fy + region.fh)
        case .bottomTrailing: return Fraction(x: region.fx + region.fw, y: region.fy + region.fh)
        }
    }

    /// The corner diagonally across, which stays put while this one moves.
    var opposite: Corner {
        switch self {
        case .topLeading: return .bottomTrailing
        case .topTrailing: return .bottomLeading
        case .bottomLeading: return .topTrailing
        case .bottomTrailing: return .topLeading
        }
    }
}

/// Region arithmetic in fractions of the screenshot.
enum RegionMath {
    /// The smallest region side, as a fraction, so a region never collapses into a line.
    static let minSide = 0.01
    /// The VoiceOver move and grow step: 5 % of the screen.
    static let step = 0.05

    /// The normalized region spanned by two points, clamped to the screenshot.
    static func region(from a: Fraction, to b: Fraction) -> RegionRect {
        let a = a.clamped, b = b.clamped
        let minX = min(a.x, b.x), minY = min(a.y, b.y)
        let width = max(abs(a.x - b.x), minSide), height = max(abs(a.y - b.y), minSide)
        return RegionRect(fx: min(minX, 1 - width), fy: min(minY, 1 - height), fw: width, fh: height)
    }

    /// The region with `corner` moved to `target` and the opposite corner kept.
    static func moving(_ corner: Corner, of region: RegionRect, to target: Fraction) -> RegionRect {
        self.region(from: corner.opposite.point(of: region), to: target)
    }

    /// The region moved so its top-left corner sits at `origin`, keeping its size inside the screenshot.
    static func moved(_ region: RegionRect, to origin: Fraction) -> RegionRect {
        RegionRect(
            fx: min(max(origin.x, 0), 1 - region.fw),
            fy: min(max(origin.y, 0), 1 - region.fh),
            fw: region.fw,
            fh: region.fh
        )
    }

    /// The region grown (positive) or shrunk (negative) by `delta` on each axis around its centre.
    static func resized(_ region: RegionRect, by delta: Double) -> RegionRect {
        let width = min(max(region.fw + delta, minSide), 1)
        let height = min(max(region.fh + delta, minSide), 1)
        let centerX = region.fx + region.fw / 2, centerY = region.fy + region.fh / 2
        return RegionRect(
            fx: min(max(centerX - width / 2, 0), 1 - width),
            fy: min(max(centerY - height / 2, 0), 1 - height),
            fw: width,
            fh: height
        )
    }
}

/// A finger, pointer or pencil on the canvas in comment mode, drawn as the touch dot and the loupe.
struct CanvasTouch: Equatable, Sendable {
    /// The touch point as fractions of the screenshot.
    var point: Fraction
    /// The region being drawn, with its live size in screenshot points.
    var drawing: RegionRect?
    /// True for a hovering pointer (crosshair) rather than a finger.
    var isPointer = false
}

/// Decides between a tap and a drag on the canvas: a drag at least 12 by 12 pt draws a
/// region, anything smaller is a tap at the touch-down point (as on the web widget).
struct PlacementTracker: Equatable {
    enum Target: Equatable {
        /// Empty canvas: a tap places or moves the pin, a drag draws a region.
        case canvas
        /// The draft pin: a drag moves the draft.
        case draftPin
        /// A region handle: a tap selects it, a drag moves that corner.
        case handle(Corner)
    }

    enum Outcome: Equatable {
        case tap(CGPoint)
        case region(from: CGPoint, to: CGPoint)
        case moveDraft(to: CGPoint)
        case moveCorner(Corner, to: CGPoint)
        case selectCorner(Corner)
    }

    let start: CGPoint
    let target: Target
    private(set) var current: CGPoint
    /// Becomes true once the finger moved past the threshold on either axis; stays true.
    private(set) var isDragging = false

    init(start: CGPoint, target: Target) {
        self.start = start
        self.target = target
        current = start
    }

    mutating func move(to point: CGPoint) {
        current = point
        if abs(point.x - start.x) > Metrics.regionThreshold || abs(point.y - start.y) > Metrics.regionThreshold {
            isDragging = true
        }
    }

    /// Whether the current drag is large enough on both axes to become a region.
    var drawsRegion: Bool {
        target == .canvas && abs(current.x - start.x) >= Metrics.regionThreshold && abs(current.y - start.y) >= Metrics.regionThreshold
    }

    func finish() -> Outcome {
        switch target {
        case .canvas:
            return drawsRegion ? .region(from: start, to: current) : .tap(start)
        case .draftPin:
            return isDragging ? .moveDraft(to: current) : .tap(start)
        case let .handle(corner):
            return isDragging ? .moveCorner(corner, to: current) : .selectCorner(corner)
        }
    }
}

/// What survives the host app being evicted while the reviewer reads the sign-in code in
/// Mail: the draft and the capture it points at, saved beside the capture file.
struct DraftRecord: Codable, Equatable, Sendable {
    /// A draft older than this is not restored.
    static let maxAge: TimeInterval = 60 * 60

    let sessionId: String
    let savedAt: Date
    let screenId: String
    let device: DeviceContext
    let windowFrame: CGRect
    /// The screenshot's size in points; nil when the session had no capture.
    let pointSize: CGSize?
    let draft: Draft
}

/// Reads and writes ``DraftRecord`` files (`<session id>.draft.json`) in the capture folder.
struct DraftStore: Sendable {
    let cache: CaptureCache

    func url(sessionId: String) -> URL {
        cache.directory.appendingPathComponent("\(sessionId).draft.json", isDirectory: false)
    }

    /// Saves the record; a failure only costs the eviction safety net, never the draft on screen.
    func save(_ record: DraftRecord) {
        do {
            try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(record)
            var url = url(sessionId: record.sessionId)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            // Nothing to surface: the draft is still in memory and on screen.
        }
    }

    /// Removes every saved draft.
    func deleteAll() {
        let files = (try? FileManager.default.contentsOfDirectory(at: cache.directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasSuffix(".draft.json") {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func delete(sessionId: String) {
        try? FileManager.default.removeItem(at: url(sessionId: sessionId))
    }

    /// The newest record younger than ``DraftRecord/maxAge`` whose capture file still exists
    /// (or that had no capture). Older or broken records are removed.
    func restorable(now: Date = Date()) -> DraftRecord? {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: cache.directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var best: DraftRecord?
        for file in files where file.lastPathComponent.hasSuffix(".draft.json") {
            guard let data = try? Data(contentsOf: file),
                  let record = try? decoder.decode(DraftRecord.self, from: data),
                  now.timeIntervalSince(record.savedAt) < DraftRecord.maxAge,
                  record.pointSize == nil || FileManager.default.fileExists(atPath: cache.fileURL(sessionId: record.sessionId).path)
            else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            if best.map({ record.savedAt > $0.savedAt }) ?? true { best = record }
        }
        return best
    }
}
