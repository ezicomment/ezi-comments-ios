import Foundation

/// A screenshot waiting to be linked to the thread just created from the same draft.
struct ScreenshotUploadJob: Equatable, Sendable {
    let threadId: String
    /// The app-private cache file holding the encoded image (`.jpg` or `.png`).
    let fileURL: URL
    /// When the create response arrived; the server links a screenshot only within 10 minutes.
    let threadCreatedAt: Date
}

enum ScreenshotUploadOutcome: Equatable, Sendable {
    /// The server stored and linked the screenshot.
    case attached(CommentAttachment)
    /// A retry answered `CONFLICT`: an earlier attempt whose response was lost linked it.
    case alreadyAttached
    /// The session ended; the job is kept and runs again through ``ScreenshotUploader/resumeAfterSignIn()``.
    case waitingForSignIn
    /// The upload gave up; the thread stays without a screenshot.
    case failed(EziError)
    /// The cache file is missing or not a JPEG or PNG file.
    case fileUnreadable
}

/// Uploads a screenshot after its thread was created, from the capture's cache file, so it
/// survives re-authentication. Network errors and 5xx answers are retried after 2, 8 and 30
/// seconds while less than 9 minutes have passed since the create response (the server's
/// link window is 10 minutes). The caller deletes the cache file after a final outcome.
actor ScreenshotUploader {
    static let retryDelays: [TimeInterval] = [2, 8, 30]
    /// Retries stop this long after the create response, inside the server's 10-minute window.
    static let retryWindow: TimeInterval = 9 * 60

    typealias Sleep = @Sendable (TimeInterval) async throws -> Void

    private let client: APIClient
    private let now: @Sendable () -> Date
    private let sleep: Sleep
    /// Jobs paused by a sign-out, by thread id, with the attempts already sent.
    private var paused: [String: (job: ScreenshotUploadJob, attempts: Int)] = [:]

    init(
        client: APIClient,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping Sleep = { seconds in try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
    ) {
        self.client = client
        self.now = now
        self.sleep = sleep
    }

    var pausedThreadIds: [String] { paused.keys.sorted() }

    func upload(_ job: ScreenshotUploadJob) async -> ScreenshotUploadOutcome {
        await run(job, attempts: 0)
    }

    /// Runs every job a sign-out paused, with its kept file; call after sign-in succeeds.
    func resumeAfterSignIn() async -> [String: ScreenshotUploadOutcome] {
        let jobs = paused
        paused = [:]
        var outcomes: [String: ScreenshotUploadOutcome] = [:]
        for (threadId, entry) in jobs {
            outcomes[threadId] = await run(entry.job, attempts: entry.attempts)
        }
        return outcomes
    }

    private func run(_ job: ScreenshotUploadJob, attempts previousAttempts: Int) async -> ScreenshotUploadOutcome {
        guard let form = UploadForm.screenshot(threadId: job.threadId, fileExtension: job.fileURL.pathExtension),
              let data = try? Data(contentsOf: job.fileURL), !data.isEmpty
        else { return .fileUnreadable }

        var attempts = previousAttempts
        var retryIndex = 0
        var lastError = EziError.conflict
        while true {
            guard elapsed(since: job) < Self.retryWindow else { return .failed(lastError) }
            attempts += 1
            do {
                return .attached(try await client.uploadScreenshot(form, data: data))
            } catch EziError.conflict where attempts > 1 {
                return .alreadyAttached
            } catch EziError.signedOut {
                paused[job.threadId] = (job, attempts)
                return .waitingForSignIn
            } catch let error as EziError where error.isTransient {
                lastError = error
                guard retryIndex < Self.retryDelays.count else { return .failed(error) }
                let delay = Self.retryDelays[retryIndex]
                retryIndex += 1
                guard elapsed(since: job) + delay < Self.retryWindow else { return .failed(error) }
                do {
                    try await sleep(delay)
                } catch {
                    return .failed(lastError)
                }
            } catch let error as EziError {
                return .failed(error)
            } catch {
                return .failed(.network)
            }
        }
    }

    private func elapsed(since job: ScreenshotUploadJob) -> TimeInterval {
        now().timeIntervalSince(job.threadCreatedAt)
    }
}
