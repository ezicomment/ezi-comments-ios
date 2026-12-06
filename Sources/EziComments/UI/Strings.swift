import CoreGraphics
import Foundation

/// The review UI copy. Strings that are only spoken by VoiceOver are marked in their names
/// (`…Label`, `…Hint`, `action…`); everything else is drawn.
enum Strings {
    static let brandName = "Ezi Comments"
    static let done = "Done"
    static let close = "Close"
    static let retry = "Retry"
    static let cancel = "Cancel"

    // Capsule
    static func capsuleLabel(_ screenId: String) -> String { "Ezi Comments, screen \(screenId)" }
    static func capsuleCountLabel(_ count: Int) -> String { "\(count) comments on this screen. Shows the list" }
    static let capsuleSignIn = "Sign in to see comments"
    /// The sign-in pill on narrow windows; its accessibility label stays `capsuleSignIn`.
    static let capsuleSignInShort = "Sign in"
    static func capsuleMarkLabel(_ count: Int) -> String {
        "Ezi Comments, \(count) \(count == 1 ? "comment" : "comments"), show list"
    }
    static let capsuleModeLabel = "Comment mode"
    static let capsuleHandleHint = "Drag to move. It stays where you drop it"
    static let capsuleCollapse = "Collapse"
    static let capsuleExpand = "Expand"
    static func capsuleCollapsedLabel(_ count: Int?) -> String {
        guard let count else { return "Ezi Comments, expand" }
        return "Ezi Comments, \(count) \(count == 1 ? "comment" : "comments"), expand"
    }
    static let actionMoveTop = "Move to top"
    static let actionMoveBottom = "Move to bottom"
    static func moveAnnounce(_ region: String) -> String { "Moved to the \(region) of the screen" }
    static let capsuleSignInHint = "Opens sign-in in the bar. Pins appear after sign-in"
    static let capsuleMode = "Comment"
    static let capsuleModeHint = "When on, tap the screen to add a comment or drag to mark an area"
    static let modeHint = "Tap to comment, drag to mark an area"
    static let modeOn = "Comment mode on"
    static let modeOff = "Comment mode off"

    // Canvas
    static func canvasLabel(_ screenId: String, _ count: Int) -> String { "Screenshot of \(screenId), \(count) comments" }
    static let canvasHint = "In comment mode, double-tap and hold, then drag to place a comment, or use the actions"
    static let actionAddCentre = "Add comment at centre"
    static let actionWholeScreen = "Comment on the whole screen"
    static let actionShowList = "Show comments list"
    static let actionZoomIn = "Zoom in"
    static let actionZoomOut = "Zoom out"
    static let zoomReset = "1x"
    static func zoomResetLabel(_ zoom: CGFloat) -> String {
        "Zoomed to \(String(format: "%.1f", Double(zoom)).replacingOccurrences(of: ".0", with: ""))x. Reset to 1x"
    }
    static func offscreenLabel(_ count: Int, _ side: EdgeSide) -> String {
        "\(count) off screen \(side.phrase). Pans to \(count == 1 ? "it" : "them")"
    }

    // Pins and draft actions
    static let actionOpen = "Open"
    static let actionMoveUp = "Move up"
    static let actionMoveDown = "Move down"
    static let actionMoveLeft = "Move left"
    static let actionMoveRight = "Move right"
    static let actionGrow = "Grow"
    static let actionShrink = "Shrink"
    static let actionNext = "Next comment"
    static let actionPrevious = "Previous comment"
    static let pinPlaced = "Pin placed"
    static func areaSelected(_ width: Int, _ height: Int) -> String { "Area selected, \(width) by \(height) points" }
    static let cornerSelected = "Corner selected. Tap where it should go."
    static func pinLabel(_ number: Int, _ name: String, resolved: Bool, replies: Int) -> String {
        "Comment \(number) by \(name), \(resolved ? "resolved" : "open"), \(repliesText(replies))"
    }
    static let pinDraft = "New comment pin"
    static let formerMember = "Former member"
    static let hiddenByAdmin = "Hidden by an admin"
    /// The name as one string for VoiceOver and plain text: "Jane Doe (former member)".
    static func authorLabel(_ author: Author) -> String {
        author.isFormerMember ? "\(author.displayName) (former member)" : author.displayName
    }
    /// The draft pin's position, spoken by VoiceOver and read by UI tests.
    static func fractionValue(_ point: Fraction) -> String {
        String(format: "%.1f %% across, %.1f %% down", point.x * 100, point.y * 100)
    }
    static let actionStepHint = "Each move is 5 % of the screen"

    // Composer
    static let composerLabel = "New comment"
    static let composerPlaceholder = "Add a comment…"
    static let composerHint = "A screenshot of this screen is attached when you post."
    static let post = "Post"
    static let posting = "Posting…"
    static let shortcut = "⌘ Return to post"
    static func characterCount(_ count: Int, _ limit: Int) -> String { "\(count) of \(limit) characters" }
    static let posted = "Comment posted"
    static let uploadProgress = "Uploading the screenshot"
    static let uploadFailed = "The screenshot did not upload. Your comment is posted."

    // Sign-in
    static let signInTitle = "Sign in to post"
    static let signInBody = "We email you a 6-digit code. Your name and email are visible to this project's team."
    static let emailLabel = "Work email"
    static let emailPlaceholder = "name@company.com"
    static let sendCode = "Email me a code"
    static let draftKept = "Your comment is kept and posts after you sign in."
    static let codeTitle = "Check your inbox"
    static func codeBody(_ email: String) -> String {
        "If \(email) can sign in, a code is on its way. It expires in 5 minutes."
    }
    static let codeLabel = "6-digit code"
    static func resendIn(_ seconds: Int) -> String { "Resend in \(seconds / 60):\(String(format: "%02d", seconds % 60))" }
    static let resend = "Resend code"
    static let useAnotherEmail = "Use another email"
    static let signInBodyGoogle = "Sign in with Google or an emailed 6-digit code. Your name and email are visible to this project's team."
    static let continueWithGoogle = "Continue with Google"
    static let signInOr = "or"
    static let googleWaiting = "Finish signing in with Google in the browser."
    static let googleCancelled = "Google sign-in was cancelled."
    static let googleRefused = "This account may not review the project."
    static let googleUnverified = "Your Google account's email is not verified. Use an emailed code instead."
    static let googleDidNotFinish = "Google sign-in did not finish. Try again, or use an emailed code."
    static let reauthTitle = "Sign in again to post your comment"
    static let reauthBody = "Your session ended. Your comment and screenshot stay on this device until they are posted."
    static func signedInAs(_ name: String) -> String { "Signed in as \(name)" }
    static let notSignedIn = "Not signed in"
    static let signOut = "Sign out"
    static let signOutFailed = "Signed out on this device. We could not reach the server and will retry next time."

    // List and card
    static let listTitle = "Comments"
    static func listSubtitle(_ screenId: String) -> String { "On this screen · \(screenId)" }
    static let showResolved = "Show resolved"
    static let listEmptyTitle = "No comments on this screen yet"
    static let listEmptyBody = "Turn on Comment, then tap anything on the screen."
    static let listLoading = "Loading comments"
    static let listErrorTitle = "Comments did not load"
    static let listErrorBody = "Check your connection and try again. Nothing you wrote was lost."
    static let showMore = "Show more"
    static func repliesText(_ count: Int) -> String { count == 1 ? "1 reply" : "\(count) replies" }
    static func position(_ index: Int, _ count: Int) -> String { "\(index) of \(count)" }
    static let statusOpen = "Open"
    static let statusResolved = "Resolved"
    static let replyPlaceholder = "Reply…"
    static let threadLoadFailed = "The replies did not load."

    // Discard
    static let discardTitle = "Discard comment?"
    static let discardBody = "Your comment has not been posted."
    static let discardConfirm = "Discard comment"
    static let discardKeep = "Keep editing"

    // Capture
    static let noCapture = "This screen can't be captured. Your comment will be posted without a screenshot."
    static let captureOffTitle = "Screenshots are off for this project"
    static let captureOffBody = "The screenshot stays on this device. Your pin and comment are posted without it."
    static let skippedText = "This screen is private, so no screenshot is attached"
    static let skippedCanvas = "Private screen"

    // Refusals
    static let readOnlyTitle = "This project is not accepting new comments right now."
    static let readOnlyDraft = "Your comment was not posted. Copy it if you want to send it another way."
    static let copyComment = "Copy comment"
    static let addOnTitle = "This SDK is not enabled for the workspace"
    static let addOnBody = "Ask a workspace owner to turn it on under Billing"
    static let addOnDraft = "Your draft is kept on this device."
    static let appNotAllowedTitle = "This app can't post comments"
    static func appNotAllowedBody(_ appId: String) -> String {
        "\(appId) is not an allowed app for this project. Ask a project owner to add it in the dashboard under Allowed apps."
    }
    static let offlinePost = "Not posted. Check your connection and try again. Nothing you wrote was lost."
    static let rateLimited = "Too many requests. Wait a moment and try again."
    static let forbidden = "You do not have access to this project."
    static let quotaExceeded = "The project has reached its limit."
    static let invalidComment = "The comment was refused. Check the text and try again."
}
