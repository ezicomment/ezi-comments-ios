import Foundation

/// Everything the review UI asks the server, behind one seam so the models are tested
/// without HTTP. The live backend wraps the client, the sign-in service and the uploader.
protocol ReviewBackend: Sendable {
    func hasSession() async -> Bool
    func session() async throws -> WidgetSession
    func listThreads(_ query: ListScreenThreadsQuery) async throws -> ScreenThreadListResponse
    func thread(id: String) async throws -> ScreenThreadView
    func createThread(_ body: CreateScreenThreadBody) async throws -> ScreenThreadView
    func reply(threadId: String, text: String) async throws -> ThreadComment
    func sendCode(email: String) async throws
    func signIn(email: String, code: String) async throws -> WidgetSession
    /// The methods the sign-in step offers; never fails (email code only by default).
    func signInMethods() async -> SignInMethods
    /// Google sign-in through the system browser; throws ``GoogleSignInError`` or ``EziError``.
    func signInWithGoogle() async throws -> WidgetSession
    func signOut() async throws
    func upload(_ job: ScreenshotUploadJob) async -> ScreenshotUploadOutcome
    func resumeUploads() async -> [String: ScreenshotUploadOutcome]
}

struct LiveReviewBackend: ReviewBackend {
    let client: APIClient
    let signInService: SignInService
    let uploader: ScreenshotUploader

    func hasSession() async -> Bool { await signInService.isSignedIn }
    func session() async throws -> WidgetSession { try await client.session() }

    func listThreads(_ query: ListScreenThreadsQuery) async throws -> ScreenThreadListResponse {
        try await client.listScreenThreads(query)
    }

    func thread(id: String) async throws -> ScreenThreadView { try await client.getScreenThread(id: id) }

    func createThread(_ body: CreateScreenThreadBody) async throws -> ScreenThreadView {
        try await client.createScreenThread(body)
    }

    func reply(threadId: String, text: String) async throws -> ThreadComment {
        try await client.addComment(threadId: threadId, AddCommentBody(text: text))
    }

    func sendCode(email: String) async throws { try await signInService.sendCode(email: email) }

    func signIn(email: String, code: String) async throws -> WidgetSession {
        try await signInService.signIn(email: email, code: code)
    }

    func signInMethods() async -> SignInMethods {
        await signInService.signInMethods(appId: Bundle.main.bundleIdentifier)
    }

    func signInWithGoogle() async throws -> WidgetSession {
        try await signInService.signInWithGoogle(appId: Bundle.main.bundleIdentifier)
    }

    func signOut() async throws { try await signInService.signOut() }
    func upload(_ job: ScreenshotUploadJob) async -> ScreenshotUploadOutcome { await uploader.upload(job) }
    func resumeUploads() async -> [String: ScreenshotUploadOutcome] { await uploader.resumeAfterSignIn() }
}

/// The host app's identity sent with every thread.
struct AppInfo: Equatable, Sendable {
    let appId: String
    let version: String
    let build: String

    static func current(bundle: Bundle = .main) -> AppInfo {
        AppInfo(
            appId: bundle.bundleIdentifier ?? "unknown.app",
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        )
    }
}
