import CoreGraphics
import Foundation
import UIKit

/// Whether the reviewer has a session. Listing needs one, so signed out shows no pins.
enum AuthState: Equatable {
    case checking
    case signedOut
    case signedIn(WidgetSession)

    var session: WidgetSession? {
        if case let .signedIn(session) = self { return session }
        return nil
    }

    var isSignedIn: Bool { session != nil }
}

/// What the composer bar (phone) or popover (tablet) shows.
enum BarStep: Equatable {
    /// The comment field and Post.
    case comment
    /// The just-in-time email step; `reauth` when a session ended mid-draft.
    case email(reauth: Bool)
    /// The 6-digit code for `email`.
    case code(email: String)
}

/// A refusal or failure shown as a calm note in the bar or the thread card.
enum ReviewNotice: Equatable {
    case readOnly
    case addOnRequired
    case appNotAllowed
    case offline
    case rateLimited
    case forbidden
    case quotaExceeded
    case invalid
    case notFound

    /// Refusals that keep Post disabled for the rest of the session (the draft is kept).
    var blocksPosting: Bool {
        switch self {
        case .readOnly, .addOnRequired, .appNotAllowed: return true
        default: return false
        }
    }

    init(_ error: EziError) {
        switch error {
        case .readOnly: self = .readOnly
        case .addOnRequired: self = .addOnRequired
        case .appNotAllowed: self = .appNotAllowed
        case .rateLimited: self = .rateLimited
        case .forbidden: self = .forbidden
        case .quotaExceeded: self = .quotaExceeded
        case .validation, .uploadTooLarge, .unsupportedImage, .conflict: self = .invalid
        case .notFound: self = .notFound
        case .network, .server, .signedOut, .signOutFailed: self = .offline
        }
    }
}

/// How the last Google sign-in ended when it did not sign in; shown in the sign-in step.
enum GoogleNotice: Equatable {
    /// A quiet status line under the Google button.
    case cancelled
    /// Danger notes above both methods, so another account or the emailed code can be tried.
    case refused, unverified, didNotFinish, rateLimited, offline

    init(_ error: Error) {
        switch error {
        case let error as GoogleSignInError:
            switch error {
            case .cancelled: self = .cancelled
            case .refused: self = .refused
            case .unverified: self = .unverified
            case .didNotFinish, .unavailable: self = .didNotFinish
            }
        case let error as EziError:
            switch error {
            case .forbidden: self = .refused
            case .rateLimited: self = .rateLimited
            case .network: self = .offline
            default: self = .didNotFinish
            }
        case is CancellationError: self = .cancelled
        default: self = .didNotFinish
        }
    }

    var message: String {
        switch self {
        case .cancelled: return Strings.googleCancelled
        case .refused: return Strings.googleRefused
        case .unverified: return Strings.googleUnverified
        case .didNotFinish: return Strings.googleDidNotFinish
        case .rateLimited: return Strings.rateLimited
        case .offline: return Strings.offlinePost
        }
    }
}

enum LoadState: Equatable {
    case idle, loading, loaded, failed
}

/// A transient message at the bottom of the canvas (announced politely).
enum ReviewToast: Equatable {
    case modeHint
    case posted
    case uploadFailed(threadId: String)
    case listFailed
    case signOutFailed
    case cornerSelected
}

enum UploadState: Equatable {
    case uploading
    case failed
}

/// Which text field should hold the keyboard. Changing it moves focus; nil hides the keyboard.
enum ReviewField: Hashable {
    case comment, reply, email, code
}

/// The state of one review: the frozen canvas, the reviewer's session, the threads of this
/// screen, the draft and its posting, sign-in, the thread card and the list. Views only
/// render it and forward gestures as fractions of the screenshot.
@MainActor
final class ReviewModel: ObservableObject {
    let session: CaptureSession
    let backend: ReviewBackend
    let app: AppInfo
    /// Where the capsule floats and whether it is collapsed, remembered per project.
    let placement: ChromePlacement

    // Session and threads
    @Published private(set) var auth: AuthState = .checking
    @Published private(set) var threads: [ScreenThreadListItem] = []
    @Published private(set) var nextCursor: String?
    @Published private(set) var listLoad: LoadState = .idle
    @Published var showResolved = true

    // Placing
    @Published private(set) var commentMode = false
    @Published private(set) var draft: Draft?
    @Published private(set) var selectedCorner: Corner?
    @Published var touch: CanvasTouch?
    @Published var hoveredThreadId: String?

    // Composer and sign-in
    @Published private(set) var barStep: BarStep = .comment
    @Published private(set) var isPosting = false
    @Published private(set) var notice: ReviewNotice?
    @Published private(set) var blockedBy: ReviewNotice?
    @Published var email = ""
    @Published private(set) var code = ""
    @Published private(set) var signInError: String?
    @Published private(set) var isSigningIn = false
    @Published private(set) var resendAvailableAt: Date?
    /// Whether the server offers Google sign-in (loaded when the sign-in step opens).
    @Published private(set) var offersGoogle = false
    /// True while the system browser is open for Google sign-in.
    @Published private(set) var isWaitingForGoogle = false
    @Published private(set) var googleNotice: GoogleNotice?
    private var googleTask: Task<Void, Never>?
    /// The email of the last sign-in, prefilled when the session ends mid-draft.
    private(set) var lastEmail: String?

    // Threads on screen
    @Published private(set) var openThreadId: String?
    @Published private(set) var openThread: ScreenThreadView?
    @Published private(set) var threadLoad: LoadState = .idle
    @Published var replyText = ""
    @Published private(set) var isReplying = false
    @Published private(set) var replyNotice: ReviewNotice?
    @Published private(set) var listOpen = false

    // Feedback
    @Published private(set) var toast: ReviewToast?
    @Published private(set) var uploads: [String: UploadState] = [:]
    @Published var confirmingDiscard = false
    @Published var focusedField: ReviewField?
    /// Draws the capsule lifted as under a finger (the state gallery's dragging state).
    @Published var showsCapsuleLifted = false

    /// Zoom and pan of the frozen canvas; anchors stay fractions whatever the zoom.
    @Published var geometry: ImageGeometry

    private let draftStore: DraftStore?
    private let now: @MainActor () -> Date
    private let announce: @MainActor (String) -> Void
    private let hintFlag: HintFlag
    private var uploadJobs: [String: ScreenshotUploadJob] = [:]
    private var toastTask: Task<Void, Never>?
    private var closed = false
    /// Called when the reviewer finishes (Done, or Done then Discard).
    var onClose: @MainActor () -> Void = {}

    init(
        session: CaptureSession,
        backend: ReviewBackend,
        app: AppInfo = .current(),
        draftStore: DraftStore? = nil,
        restoredDraft: Draft? = nil,
        placement: ChromePlacement? = nil,
        hintFlag: HintFlag = .userDefaults(),
        now: @escaping @MainActor () -> Date = { Date() },
        announce: @escaping @MainActor (String) -> Void = { UIAccessibility.post(notification: .announcement, argument: $0) }
    ) {
        self.session = session
        self.backend = backend
        self.app = app
        self.placement = placement ?? ChromePlacement()
        self.draftStore = draftStore
        self.hintFlag = hintFlag
        self.now = now
        self.announce = announce
        geometry = ImageGeometry(frame: session.capture?.windowFrame ?? session.windowFrame)
        if let restoredDraft {
            draft = restoredDraft
            commentMode = true
        }
    }

    // MARK: Derived state

    /// Threads drawn on the canvas: none while signed out (listing needs a session).
    var visibleThreads: [ScreenThreadListItem] {
        guard auth.isSignedIn else { return [] }
        return showResolved ? threads : threads.filter { $0.status != .resolved }
    }

    /// Pin numbers follow creation order, as on the web widget.
    func number(of threadId: String) -> Int? {
        threads.firstIndex { $0.id == threadId }.map { $0 + 1 }
    }

    var isBarVisible: Bool { draft != nil || barStep != .comment }
    var canPost: Bool {
        guard let draft, draft.hasText, !isPosting, blockedBy == nil else { return false }
        return draft.text.count <= Self.maxTextLength
    }

    /// The server's `COMMENT_TEXT_MAX_LENGTH`.
    static let maxTextLength = 5000

    /// Screenshots are posted when the project captures and this screen has a capture.
    var capturesScreenshot: Bool {
        session.capture != nil && auth.session?.project.screenshotCapture != false
    }

    var isZoomed: Bool { geometry.isZoomed }

    // MARK: Loading

    /// Checks the stored session and loads this screen's threads.
    func start() async {
        guard await backend.hasSession() else {
            auth = .signedOut
            return
        }
        do {
            let session = try await backend.session()
            auth = .signedIn(session)
            await reloadThreads()
        } catch EziError.signedOut {
            auth = .signedOut
        } catch {
            // The server could not be reached: keep the token, show the offline state.
            auth = .signedOut
            listLoad = .failed
            showToast(.listFailed, sticky: true)
        }
    }

    func reloadThreads() async {
        guard auth.isSignedIn else { return }
        listLoad = .loading
        do {
            let response = try await backend.listThreads(query(cursor: nil))
            threads = Self.ordered(response.threads)
            nextCursor = response.nextCursor
            listLoad = .loaded
            if toast == .listFailed { dismissToast() }
        } catch {
            handleReadError(error)
        }
    }

    /// The next page ("Show more").
    func loadMore() async {
        guard auth.isSignedIn, let cursor = nextCursor, listLoad != .loading else { return }
        listLoad = .loading
        do {
            let response = try await backend.listThreads(query(cursor: cursor))
            let known = Set(threads.map(\.id))
            threads = Self.ordered(threads + response.threads.filter { !known.contains($0.id) })
            nextCursor = response.nextCursor
            listLoad = .loaded
        } catch {
            handleReadError(error)
        }
    }

    private func query(cursor: String?) -> ListScreenThreadsQuery {
        ListScreenThreadsQuery(platform: .ios, appId: app.appId, screenId: session.screenId, cursor: cursor, limit: 50)
    }

    private func handleReadError(_ error: Error) {
        if case EziError.signedOut = error {
            becomeSignedOut()
            return
        }
        // A refusal (app not allowed, add-on missing) is not a connection problem: show it as
        // the posting refusal, with no offline toast and no offline mark on the capsule.
        if let eziError = error as? EziError {
            let refusal = ReviewNotice(eziError)
            if refusal.blocksPosting {
                listLoad = .loaded
                notice = refusal
                blockedBy = refusal
                return
            }
        }
        listLoad = .failed
        showToast(.listFailed, sticky: true)
    }

    static func ordered(_ threads: [ScreenThreadListItem]) -> [ScreenThreadListItem] {
        threads.sorted { $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt }
    }

    // MARK: Comment mode and placing

    func setCommentMode(_ on: Bool) {
        guard on != commentMode else { return }
        commentMode = on
        announce(on ? Strings.modeOn : Strings.modeOff)
        if on {
            closeThread()
            if !hintFlag.wasShown() {
                hintFlag.markShown()
                showToast(.modeHint, duration: 4)
            }
        } else {
            selectedCorner = nil
            touch = nil
            if toast == .modeHint { dismissToast() }
        }
    }

    /// A tap in comment mode: places the draft pin, moves it (tap-then-tap) or moves the
    /// selected region corner. A tap while typing only hides the keyboard.
    func tap(at fraction: Fraction) {
        if toast == .modeHint { dismissToast() }
        if focusedField != nil {
            focusedField = nil
            return
        }
        guard commentMode, isInside(fraction) else { return }
        let point = fraction.clamped
        if let corner = selectedCorner, let region = draft?.region {
            updateDraft { $0.region = RegionMath.moving(corner, of: region, to: point); $0.point = Fraction(x: $0.region!.fx, y: $0.region!.fy) }
            selectedCorner = nil
            announceRegion()
            return
        }
        if var existing = draft {
            if let region = existing.region {
                existing.region = RegionMath.moved(region, to: point)
                existing.point = Fraction(x: existing.region!.fx, y: existing.region!.fy)
            } else {
                existing.point = point
            }
            setDraft(existing)
        } else {
            closeThread()
            setDraft(Draft(point: point))
        }
        announce(Strings.pinPlaced)
    }

    /// A drag of at least 12 by 12 pt in comment mode: a region with the pin on its top-left corner.
    func drawRegion(from start: Fraction, to end: Fraction) {
        guard commentMode else { return }
        let region = RegionMath.region(from: start, to: end)
        closeThread()
        if var existing = draft {
            existing.region = region
            existing.point = Fraction(x: region.fx, y: region.fy)
            setDraft(existing)
        } else {
            setDraft(Draft(point: Fraction(x: region.fx, y: region.fy), region: region))
        }
        selectedCorner = nil
        announceRegion()
    }

    /// Dragging the draft pin moves the whole draft.
    func moveDraft(to fraction: Fraction) {
        guard var existing = draft else { return }
        let point = fraction.clamped
        if let region = existing.region {
            existing.region = RegionMath.moved(region, to: point)
            existing.point = Fraction(x: existing.region!.fx, y: existing.region!.fy)
        } else {
            existing.point = point
        }
        setDraft(existing)
    }

    /// Dragging a handle moves that corner.
    func moveCorner(_ corner: Corner, to fraction: Fraction) {
        guard let region = draft?.region else { return }
        updateDraft {
            $0.region = RegionMath.moving(corner, of: region, to: fraction)
            $0.point = Fraction(x: $0.region!.fx, y: $0.region!.fy)
        }
        selectedCorner = nil
    }

    /// Tapping a handle selects it; the next tap moves that corner (single-pointer alternative).
    func selectCorner(_ corner: Corner) {
        guard draft?.region != nil else { return }
        selectedCorner = selectedCorner == corner ? nil : corner
        if selectedCorner != nil {
            announce(Strings.cornerSelected)
            showToast(.cornerSelected, duration: 4)
        } else if toast == .cornerSelected {
            dismissToast()
        }
    }

    enum Direction { case up, down, left, right }

    /// The VoiceOver move actions: 5 % steps.
    func nudge(_ direction: Direction) {
        guard let current = draft else { return }
        var origin = current.point
        switch direction {
        case .up: origin.y -= RegionMath.step
        case .down: origin.y += RegionMath.step
        case .left: origin.x -= RegionMath.step
        case .right: origin.x += RegionMath.step
        }
        moveDraft(to: origin)
    }

    func resizeRegion(grow: Bool) {
        guard let region = draft?.region else { return }
        updateDraft {
            $0.region = RegionMath.resized(region, by: grow ? RegionMath.step : -RegionMath.step)
            $0.point = Fraction(x: $0.region!.fx, y: $0.region!.fy)
        }
        announceRegion()
    }

    /// "Add comment at centre": a pin at the centre of what the reviewer sees.
    func addAtCentre() {
        if !commentMode { setCommentMode(true) }
        tap(at: geometry.visibleCenter)
    }

    /// A region covering the whole screenshot, for a comment about the screen as a whole.
    func selectWholeScreen() {
        if !commentMode { setCommentMode(true) }
        drawRegion(from: Fraction(x: 0, y: 0), to: Fraction(x: 1, y: 1))
    }

    func setDraftText(_ text: String) {
        guard draft != nil else { return }
        updateDraft { $0.text = text }
        if notice == .offline || notice == .invalid || notice == .rateLimited { notice = nil }
    }

    private func isInside(_ fraction: Fraction) -> Bool {
        (0...1).contains(fraction.x) && (0...1).contains(fraction.y)
    }

    private func updateDraft(_ change: (inout Draft) -> Void) {
        guard var value = draft else { return }
        change(&value)
        setDraft(value)
    }

    private func setDraft(_ value: Draft?) {
        // A new draft means the reviewer is working in the review again: expand the capsule.
        if draft == nil, value != nil { placement.setCollapsed(false) }
        draft = value
        persistDraft()
    }

    private func announceRegion() {
        guard let region = draft?.region else { return }
        let size = geometry.size
        announce(Strings.areaSelected(Int((region.fw * size.width).rounded()), Int((region.fh * size.height).rounded())))
    }

    private func persistDraft() {
        guard let draftStore else { return }
        guard let draft else {
            draftStore.delete(sessionId: session.id)
            return
        }
        draftStore.save(DraftRecord(
            sessionId: session.id,
            savedAt: now(),
            screenId: session.screenId,
            device: session.device,
            windowFrame: session.capture?.windowFrame ?? session.windowFrame,
            pointSize: session.capture?.pointSize,
            draft: draft
        ))
    }

    // MARK: Posting

    /// Posts the draft: signed out, the bar turns into the sign-in step and the same draft
    /// posts after the code. The thread is created first; the screenshot uploads after.
    func post() async {
        guard let current = draft, current.hasText, !isPosting, blockedBy == nil else { return }
        guard let widgetSession = auth.session else {
            focusedField = nil
            startSignIn(reauth: false)
            return
        }
        isPosting = true
        notice = nil
        defer { isPosting = false }
        let body = CreateScreenThreadBody(
            target: ScreenTarget(
                platform: .ios, framework: .native, appId: app.appId, screenId: session.screenId,
                appVersion: app.version, build: app.build
            ),
            screenAnchor: ScreenAnchor(
                point: ScreenPoint(fx: current.point.x, fy: current.point.y),
                region: current.region,
                viewHint: session.viewHint(atFraction: current.point.x, current.point.y),
                device: session.device
            ),
            comment: NewComment(text: current.trimmedText),
            clientRequestId: current.clientRequestId
        )
        do {
            let thread = try await backend.createThread(body)
            let createdAt = now()
            posted(thread)
            if session.capture != nil, widgetSession.project.screenshotCapture, let fileURL = session.capture?.fileURL {
                let job = ScreenshotUploadJob(threadId: thread.id, fileURL: fileURL, threadCreatedAt: createdAt)
                await upload(job)
            }
        } catch EziError.signedOut {
            becomeSignedOut()
            startSignIn(reauth: true)
        } catch let error as EziError {
            let refusal = ReviewNotice(error)
            notice = refusal
            if refusal.blocksPosting { blockedBy = refusal }
        } catch {
            notice = .offline
        }
    }

    private func posted(_ thread: ScreenThreadView) {
        if !threads.contains(where: { $0.id == thread.id }) {
            threads = Self.ordered(threads + [ScreenThreadListItem(thread)])
        }
        setDraft(nil)
        selectedCorner = nil
        touch = nil
        focusedField = nil
        commentMode = false
        notice = nil
        showToast(.posted, duration: 3)
        announce(Strings.posted)
    }

    func upload(_ job: ScreenshotUploadJob) async {
        uploadJobs[job.threadId] = job
        uploads[job.threadId] = .uploading
        session.keepsCaptureFile = true
        let outcome = await backend.upload(job)
        handleUpload(outcome, threadId: job.threadId)
    }

    func retryUpload(threadId: String) async {
        guard let job = uploadJobs[threadId] else { return }
        dismissToast()
        await upload(job)
    }

    private func handleUpload(_ outcome: ScreenshotUploadOutcome, threadId: String) {
        switch outcome {
        case .attached, .alreadyAttached:
            uploads[threadId] = nil
            uploadJobs[threadId] = nil
        case .waitingForSignIn:
            // Paused with its file; it resumes after sign-in.
            if auth.isSignedIn { becomeSignedOut() }
            if barStep == .comment { startSignIn(reauth: true) }
            return
        case .failed, .fileUnreadable:
            uploads[threadId] = .failed
            showToast(.uploadFailed(threadId: threadId), sticky: true)
            announce(Strings.uploadFailed)
        }
        releaseCaptureFileIfIdle()
    }

    /// The capture file is kept while an upload may still need it; after the final outcome
    /// it is deleted at once when the review already closed, otherwise when it closes.
    private func releaseCaptureFileIfIdle() {
        guard !uploads.values.contains(.uploading) else { return }
        if closed {
            session.deleteCaptureFile()
        } else {
            session.keepsCaptureFile = false
        }
    }

    // MARK: Sign-in

    /// The email step in the bar; from the capsule pill (no draft) or at Post.
    func startSignIn(reauth: Bool) {
        signInError = nil
        googleNotice = nil
        code = ""
        if reauth, let lastEmail, email.isEmpty { email = lastEmail }
        barStep = .email(reauth: reauth)
        closeThread()
        listOpen = false
        focusedField = .email
        Task { await loadSignInMethods() }
    }

    func cancelSignIn() {
        googleTask?.cancel()
        barStep = .comment
        signInError = nil
        googleNotice = nil
        focusedField = nil
    }

    /// Asks the server which methods to offer; the service caches the answer.
    func loadSignInMethods() async {
        offersGoogle = await backend.signInMethods().offersGoogle
    }

    /// Opens Google sign-in in the system browser. The email field stays usable afterwards,
    /// whatever the outcome. Returns the running sign-in when it started one.
    @discardableResult
    func continueWithGoogle() -> Task<Void, Never>? {
        guard offersGoogle, !isSigningIn, googleTask == nil else { return nil }
        isSigningIn = true
        isWaitingForGoogle = true
        googleNotice = nil
        signInError = nil
        focusedField = nil
        let task = Task { await runGoogleSignIn() }
        googleTask = task
        return task
    }

    /// Cancel in the waiting row: closes the browser; the step returns quietly.
    func cancelGoogleSignIn() {
        googleTask?.cancel()
    }

    private func runGoogleSignIn() async {
        defer {
            isSigningIn = false
            isWaitingForGoogle = false
            googleTask = nil
        }
        do {
            let widgetSession = try await backend.signInWithGoogle()
            isWaitingForGoogle = false
            await finishSignIn(widgetSession)
        } catch {
            let notice = GoogleNotice(error)
            googleNotice = notice
            announce(notice.message)
        }
    }

    /// The session is open: the step closes, pins load, paused uploads resume and a kept
    /// draft posts.
    private func finishSignIn(_ widgetSession: WidgetSession) async {
        auth = .signedIn(widgetSession)
        barStep = .comment
        code = ""
        googleNotice = nil
        focusedField = nil
        await reloadThreads()
        await resumeUploads()
        if let draft, draft.hasText { await post() }
    }

    func sendCode() async {
        guard !isSigningIn else { return }
        isSigningIn = true
        signInError = nil
        defer { isSigningIn = false }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await backend.sendCode(email: address)
            email = address
            code = ""
            resendAvailableAt = now().addingTimeInterval(60)
            barStep = .code(email: address)
            focusedField = .code
        } catch let error as EziError {
            signInError = Self.message(for: error, field: "email")
        } catch {
            signInError = Strings.offlinePost
        }
    }

    /// Keeps digits only, at most six (a pasted code works); the sixth digit submits.
    /// Returns the submission when it started one.
    @discardableResult
    func setCode(_ value: String) -> Task<Void, Never>? {
        let digits = String(value.filter(\.isASCIIDigitCharacter).prefix(6))
        code = digits
        guard digits.count == 6 else { return nil }
        return Task { await submitCode() }
    }

    func submitCode() async {
        guard case let .code(address) = barStep, code.count == 6, !isSigningIn else { return }
        isSigningIn = true
        signInError = nil
        defer { isSigningIn = false }
        do {
            let widgetSession = try await backend.signIn(email: address, code: code)
            lastEmail = address
            await finishSignIn(widgetSession)
        } catch let error as EziError {
            signInError = Self.message(for: error, field: "otp")
            code = ""
        } catch {
            signInError = Strings.offlinePost
            code = ""
        }
    }

    func useAnotherEmail() {
        code = ""
        signInError = nil
        barStep = .email(reauth: false)
        focusedField = .email
    }

    func resendCode() async {
        guard let available = resendAvailableAt, now() >= available else { return }
        await sendCode()
    }

    private func resumeUploads() async {
        let outcomes = await backend.resumeUploads()
        for (threadId, outcome) in outcomes { handleUpload(outcome, threadId: threadId) }
    }

    static func message(for error: EziError, field: String) -> String {
        switch error {
        case let .validation(fields):
            return fields.first(where: { $0.path == field })?.message ?? fields.first?.message ?? Strings.invalidComment
        case .rateLimited: return Strings.rateLimited
        case .forbidden: return Strings.forbidden
        default: return Strings.offlinePost
        }
    }

    /// The session ended: pins leave the canvas until the reviewer signs in again.
    private func becomeSignedOut() {
        auth = .signedOut
        threads = []
        nextCursor = nil
        listLoad = .idle
        closeThread()
        listOpen = false
    }

    /// Signs out from the list footer. A sign-out that did not reach the server still
    /// signs out here and is retried at the next launch.
    func signOut() async {
        do {
            try await backend.signOut()
            becomeSignedOut()
        } catch {
            becomeSignedOut()
            showToast(.signOutFailed, duration: 6)
            announce(Strings.signOutFailed)
        }
    }

    // MARK: Threads

    /// Opens a pin's thread. The phone list sheet closes (one sheet at a time); the tablet
    /// side panel stays (`keepList`).
    func openThread(_ id: String, keepList: Bool = false) async {
        guard auth.isSignedIn else { return }
        if openThreadId != id { placement.setCollapsed(false) }
        if !keepList { listOpen = false }
        selectedCorner = nil
        if openThreadId != id {
            replyText = ""
            replyNotice = nil
        }
        openThreadId = id
        if openThread?.id != id { openThread = nil }
        threadLoad = .loading
        do {
            let thread = try await backend.thread(id: id)
            guard openThreadId == id else { return }
            openThread = thread
            threadLoad = .loaded
        } catch {
            if case EziError.signedOut = error { becomeSignedOut(); return }
            guard openThreadId == id else { return }
            threadLoad = .failed
        }
    }

    func closeThread() {
        openThreadId = nil
        openThread = nil
        threadLoad = .idle
        if focusedField == .reply { focusedField = nil }
    }

    /// The neighbouring pin in number order (swipe on the card, or the VoiceOver actions).
    func neighbour(of id: String, offset: Int) -> String? {
        let list = visibleThreads
        guard let index = list.firstIndex(where: { $0.id == id }), !list.isEmpty else { return nil }
        let next = (index + offset + list.count) % list.count
        return next == index ? nil : list[next].id
    }

    func reply() async {
        guard let threadId = openThreadId, !isReplying, blockedBy != .readOnly else { return }
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isReplying = true
        replyNotice = nil
        defer { isReplying = false }
        do {
            let comment = try await backend.reply(threadId: threadId, text: text)
            replyText = ""
            if let thread = openThread, thread.id == threadId {
                openThread = thread.appending(comment)
            }
            if let index = threads.firstIndex(where: { $0.id == threadId }) {
                threads[index] = threads[index].withCommentCount(threads[index].commentCount + 1)
            }
            announce(Strings.posted)
        } catch EziError.signedOut {
            becomeSignedOut()
            startSignIn(reauth: true)
        } catch let error as EziError {
            replyNotice = ReviewNotice(error)
            if error == .readOnly { blockedBy = .readOnly }
        } catch {
            replyNotice = .offline
        }
    }

    func openList() {
        guard auth.isSignedIn else {
            startSignIn(reauth: false)
            return
        }
        closeThread()
        listOpen = true
        if listLoad == .idle || listLoad == .failed { Task { await reloadThreads() } }
    }

    func closeList() {
        listOpen = false
    }

    // MARK: Zoom

    func zoom(by factor: CGFloat, around anchor: CGPoint? = nil) {
        let point = anchor ?? CGPoint(x: geometry.frame.midX, y: geometry.frame.midY)
        geometry = geometry.zoomed(to: geometry.zoom * factor, around: point)
    }

    func resetZoom() {
        geometry = geometry.reset()
    }

    func center(on fraction: Fraction) {
        geometry = geometry.centered(on: fraction)
    }

    // MARK: Floating capsule

    /// Collapses the capsule to the mark, or expands it again.
    func setCapsuleCollapsed(_ collapsed: Bool) {
        placement.setCollapsed(collapsed)
    }

    /// The capsule (or, collapsed, its mark) was dropped or moved by a VoiceOver action at
    /// `fraction`; the new place is announced once.
    func moveCapsule(to fraction: CGPoint, region: String) {
        if placement.collapsed {
            placement.moveMark(fraction)
        } else {
            placement.moveCapsule(fraction)
        }
        announce(Strings.moveAnnounce(region))
    }

    // MARK: Toasts

    func showToast(_ value: ReviewToast, duration: TimeInterval = 4, sticky: Bool = false) {
        toastTask?.cancel()
        toast = value
        guard !sticky else { return }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if self?.toast == value { self?.toast = nil }
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        toast = nil
    }

    // MARK: Closing

    /// Done: closes at once, or asks "Discard comment?" when unsent text exists.
    func requestClose() {
        focusedField = nil
        if draft?.hasText == true {
            confirmingDiscard = true
        } else {
            discardAndClose()
        }
    }

    /// Escape on a hardware keyboard closes the top layer, then the review.
    func escape() {
        if focusedField != nil {
            focusedField = nil
        } else if barStep != .comment {
            cancelSignIn()
        } else if openThreadId != nil {
            closeThread()
        } else if listOpen {
            closeList()
        } else if selectedCorner != nil {
            selectedCorner = nil
        } else {
            requestClose()
        }
    }

    func discardAndClose() {
        confirmingDiscard = false
        setDraft(nil)
        onClose()
    }

    /// The window closed: the capture file goes now unless an upload still needs it.
    func reviewClosed() {
        closed = true
        toastTask?.cancel()
        if draft == nil { draftStore?.delete(sessionId: session.id) }
    }

    // MARK: Test and gallery seams

    /// Sets state directly; used by the state gallery and tests to start from a given screen.
    func preset(
        auth: AuthState? = nil,
        threads: [ScreenThreadListItem]? = nil,
        commentMode: Bool? = nil,
        draft: Draft?? = nil,
        selectedCorner: Corner?? = nil,
        barStep: BarStep? = nil,
        notice: ReviewNotice?? = nil,
        blockedBy: ReviewNotice?? = nil,
        listLoad: LoadState? = nil,
        listOpen: Bool? = nil,
        openThread: ScreenThreadView?? = nil,
        uploads: [String: UploadState]? = nil,
        toast: ReviewToast?? = nil,
        code: String? = nil,
        resendAvailableAt: Date?? = nil,
        offersGoogle: Bool? = nil,
        isWaitingForGoogle: Bool? = nil,
        googleNotice: GoogleNotice?? = nil
    ) {
        if let auth { self.auth = auth }
        if let threads { self.threads = Self.ordered(threads) }
        if let commentMode { self.commentMode = commentMode }
        if let draft { self.draft = draft }
        if let selectedCorner { self.selectedCorner = selectedCorner }
        if let barStep { self.barStep = barStep }
        if let notice { self.notice = notice }
        if let blockedBy { self.blockedBy = blockedBy }
        if let listLoad { self.listLoad = listLoad }
        if let listOpen { self.listOpen = listOpen }
        if let openThread {
            self.openThread = openThread
            openThreadId = openThread?.id
            threadLoad = openThread == nil ? .idle : .loaded
        }
        if let uploads { self.uploads = uploads }
        if let toast { toastTask?.cancel(); self.toast = toast }
        if let code { self.code = code }
        if let resendAvailableAt { self.resendAvailableAt = resendAvailableAt }
        if let offersGoogle { self.offersGoogle = offersGoogle }
        if let isWaitingForGoogle { self.isWaitingForGoogle = isWaitingForGoogle }
        if let googleNotice { self.googleNotice = googleNotice }
    }
}

/// Remembers that the first-run comment mode hint was shown.
struct HintFlag {
    let wasShown: @MainActor () -> Bool
    let markShown: @MainActor () -> Void

    static func userDefaults() -> HintFlag {
        let key = "ezi-comments.comment-mode-hint-shown"
        return HintFlag(
            wasShown: { UserDefaults.standard.bool(forKey: key) },
            markShown: { UserDefaults.standard.set(true, forKey: key) }
        )
    }

    static func inMemory(shown: Bool = false) -> HintFlag {
        final class Box: @unchecked Sendable { var shown: Bool; init(_ shown: Bool) { self.shown = shown } }
        let box = Box(shown)
        return HintFlag(wasShown: { box.shown }, markShown: { box.shown = true })
    }
}

extension Character {
    var isASCIIDigitCharacter: Bool { ("0"..."9").contains(self) }
}

extension ScreenThreadListItem {
    /// The list row of a thread just created or loaded in full.
    init(_ thread: ScreenThreadView) {
        self.init(
            id: thread.id,
            pageKey: thread.pageKey,
            target: thread.target,
            screenAnchor: thread.screenAnchor,
            status: thread.status,
            lifecycle: thread.lifecycle,
            commentCount: thread.commentCount,
            createdBy: thread.createdBy,
            createdAt: thread.createdAt,
            updatedAt: thread.updatedAt,
            lastActivityAt: thread.lastActivityAt,
            externalLinks: thread.externalLinks,
            rootComment: thread.comments.first.map { RootComment(text: $0.text, createdAt: $0.createdAt) },
            fixUrl: thread.fix?.url,
            claimedVia: thread.claim?.via
        )
    }

    func withCommentCount(_ count: Int) -> ScreenThreadListItem {
        ScreenThreadListItem(
            id: id, pageKey: pageKey, target: target, screenAnchor: screenAnchor, status: status,
            lifecycle: lifecycle, commentCount: count, createdBy: createdBy, createdAt: createdAt,
            updatedAt: updatedAt, lastActivityAt: lastActivityAt, externalLinks: externalLinks,
            rootComment: rootComment, fixUrl: fixUrl, claimedVia: claimedVia
        )
    }

    var anchorFraction: Fraction {
        Fraction(x: screenAnchor.point.fx, y: screenAnchor.point.fy)
    }
}

extension ScreenThreadView {
    func appending(_ comment: ThreadComment) -> ScreenThreadView {
        ScreenThreadView(
            id: id, pageKey: pageKey, target: target, screenAnchor: screenAnchor, status: status,
            lifecycle: lifecycle, commentCount: commentCount + 1, createdBy: createdBy, createdAt: createdAt,
            updatedAt: updatedAt, lastActivityAt: comment.createdAt, externalLinks: externalLinks,
            comments: comments + [comment], resolvedBy: resolvedBy, resolvedAt: resolvedAt,
            approval: approval, claim: claim, fix: fix, provenance: provenance, viewer: viewer
        )
    }
}
