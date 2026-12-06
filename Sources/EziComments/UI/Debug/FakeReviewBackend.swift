#if DEBUG
import Foundation

/// An in-memory server for the state gallery and the example app's UI tests: sessions,
/// email codes, screen threads with replay by `clientRequestId`, replies and uploads, with
/// switchable refusals. Debug builds only.
actor FakeReviewBackend: ReviewBackend {
    static let validCode = "482913"

    struct Options: Sendable {
        var signedIn = true
        /// Every create answers this error (the draft is kept).
        var createError: EziError?
        /// Listing answers this error.
        var listError: EziError?
        /// The first create answers `signedOut`, then succeeds after sign-in.
        var expireOnFirstCreate = false
        var screenshotCapture = true
        var uploadOutcome: ScreenshotUploadOutcome?
        var signOutFails = false
        /// Seconds every call waits, so loading states are visible.
        var latency: TimeInterval = 0
        /// Whether `sign-in-methods` lists Google.
        var offersGoogle = false
        /// How Google sign-in ends: nil signs in, an error is thrown after the latency.
        var googleError: GoogleSignInError?
    }

    private var options: Options
    private var signedIn: Bool
    private var threads: [ScreenThreadView]
    private var created: [String: String] = [:]
    private var pausedUploads: [ScreenshotUploadJob] = []
    private(set) var createRequests: [CreateScreenThreadBody] = []
    private(set) var uploadJobs: [ScreenshotUploadJob] = []
    private var counter = 100

    init(options: Options = Options(), threads: [ScreenThreadView] = []) {
        self.options = options
        signedIn = options.signedIn
        self.threads = threads
    }

    private var user: Author { Author(id: "user_dana", displayName: "Dana Ito") }

    private var widgetSession: WidgetSession {
        WidgetSession(
            project: .init(id: "proj_fieldbook", name: "Fieldbook", screenshotCapture: options.screenshotCapture),
            user: user,
            access: .allowed
        )
    }

    private func wait() async {
        guard options.latency > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(options.latency * 1_000_000_000))
    }

    private func requireSession() throws {
        guard signedIn else { throw EziError.signedOut }
    }

    func hasSession() async -> Bool { signedIn }

    func session() async throws -> WidgetSession {
        await wait()
        try requireSession()
        return widgetSession
    }

    func listThreads(_ query: ListScreenThreadsQuery) async throws -> ScreenThreadListResponse {
        await wait()
        try requireSession()
        if let error = options.listError { throw error }
        let items = threads.filter { $0.target.screenId == query.screenId }.map(ScreenThreadListItem.init)
        return ScreenThreadListResponse(threads: items, nextCursor: nil)
    }

    func thread(id: String) async throws -> ScreenThreadView {
        await wait()
        try requireSession()
        guard let thread = threads.first(where: { $0.id == id }) else { throw EziError.notFound }
        return thread
    }

    func createThread(_ body: CreateScreenThreadBody) async throws -> ScreenThreadView {
        await wait()
        try requireSession()
        createRequests.append(body)
        if options.expireOnFirstCreate {
            options.expireOnFirstCreate = false
            signedIn = false
            throw EziError.signedOut
        }
        if let error = options.createError { throw error }
        if let existing = created[body.clientRequestId], let thread = threads.first(where: { $0.id == existing }) {
            return thread
        }
        counter += 1
        let now = Self.iso(Date())
        let thread = ScreenThreadView(
            id: "thr_\(counter)",
            pageKey: "app:ios:\(body.target.appId):\(body.target.screenId)",
            target: body.target,
            screenAnchor: body.screenAnchor,
            status: .open,
            lifecycle: .open,
            commentCount: 1,
            createdBy: user,
            createdAt: now,
            updatedAt: now,
            lastActivityAt: now,
            externalLinks: [],
            comments: [ThreadComment(id: "cmt_\(counter)", author: user, text: body.comment.text, attachments: [], agent: nil, createdAt: now)],
            resolvedBy: nil,
            resolvedAt: nil,
            approval: nil,
            claim: nil,
            fix: nil,
            provenance: nil,
            viewer: ThreadViewer(canDelete: true, canApprove: false)
        )
        threads.append(thread)
        created[body.clientRequestId] = thread.id
        return thread
    }

    func reply(threadId: String, text: String) async throws -> ThreadComment {
        await wait()
        try requireSession()
        if let error = options.createError, error == .readOnly { throw error }
        guard let index = threads.firstIndex(where: { $0.id == threadId }) else { throw EziError.notFound }
        counter += 1
        let comment = ThreadComment(id: "cmt_\(counter)", author: user, text: text, attachments: [], agent: nil, createdAt: Self.iso(Date()))
        threads[index] = threads[index].appending(comment)
        return comment
    }

    func sendCode(email: String) async throws {
        await wait()
        _ = try SignInService.validatedEmail(email)
    }

    func signIn(email: String, code: String) async throws -> WidgetSession {
        await wait()
        guard code == Self.validCode else {
            throw EziError.validation(fields: [EziFieldError(path: "otp", message: "The code is not valid or has expired")])
        }
        signedIn = true
        return widgetSession
    }

    func signInMethods() async -> SignInMethods {
        options.offersGoogle ? SignInMethods(methods: [SignInMethods.emailCode, SignInMethods.google]) : .emailOnly
    }

    func signInWithGoogle() async throws -> WidgetSession {
        await wait()
        try Task.checkCancellation()
        if let error = options.googleError { throw error }
        signedIn = true
        return widgetSession
    }

    func signOut() async throws {
        signedIn = false
        if options.signOutFails { throw EziError.signOutFailed }
    }

    func upload(_ job: ScreenshotUploadJob) async -> ScreenshotUploadOutcome {
        await wait()
        uploadJobs.append(job)
        guard signedIn else {
            pausedUploads.append(job)
            return .waitingForSignIn
        }
        if let outcome = options.uploadOutcome { return outcome }
        try? await Task.sleep(nanoseconds: 600_000_000)
        return .alreadyAttached
    }

    func resumeUploads() async -> [String: ScreenshotUploadOutcome] {
        let jobs = pausedUploads
        pausedUploads = []
        var outcomes: [String: ScreenshotUploadOutcome] = [:]
        for job in jobs { outcomes[job.threadId] = await upload(job) }
        return outcomes
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
#endif
