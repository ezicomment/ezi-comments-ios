#if DEBUG
import UIKit

/// Debug-only tools for the example app: render any mockup state from fixture data for
/// screenshots, and run the review UI against an in-memory server for UI tests. Compiled
/// only in debug builds, so release hosts never contain it.
@_spi(StateGallery)
@MainActor
public enum EziStateGallery {
    /// Every renderable state id, `state` or `state.variant`, as in the mockups.
    public static let stateIds: [String] = [
        "review", "signed-out-canvas", "signed-out-canvas.sign-in", "comment-mode", "placing-pin",
        "drawing-region", "draft-adjust", "draft-adjust.tap", "composer-idle", "composer-typing",
        "sign-in-email", "sign-in-code", "posting", "upload-failed", "thread-card", "thread-card.keyboard",
        "thread-list", "thread-list.empty", "thread-list.loading", "discard", "capture-unavailable",
        "capture-unavailable.off", "capture-unavailable.private", "read-only", "add-on-required",
        "app-not-allowed", "auth-expired", "sign-out-failed", "offline", "offline.post", "large-text",
        "zoomed-placing", "zoomed-typing", "tablet-zoomed-hover", "tablet-hardware-keyboard",
        "tablet-hover", "tablet-hover.crosshair", "capsule-moved", "capsule-moved.dragging", "capsule-collapsed",
        "capsule-collapsed-moved", "launcher-moved", "capsule-keyboard", "capsule-narrow", "capsule-narrow.signed-in",
        "deleted-author", "deleted-author.list", "former-member", "former-member.list",
        "google-sign-in", "google-waiting", "google-error", "google-error.refused",
    ]

    /// States whose mockup shows the soft keyboard; the field is focused when they open.
    public static let keyboardStateIds: Set<String> = [
        "signed-out-canvas.sign-in", "composer-typing", "sign-in-email", "sign-in-code",
        "thread-card.keyboard", "large-text", "zoomed-typing", "capsule-keyboard",
    ]

    /// Makes the next `show()` use the in-memory server, configured from launch arguments:
    /// `-EziFakeSignedIn NO`, `-EziFakeCreateError readOnly|addOnRequired|appNotAllowed|offline`,
    /// `-EziFakeExpireOnPost YES`, `-EziFakeThreads none|sample`, `-EziFakeLatency <seconds>`,
    /// `-EziFakeGoogle on|cancelled|refused` (Google listed; how its sign-in ends).
    /// Saved drafts are removed first unless `-EziKeepDrafts YES` (to test the restore), and the
    /// capsule and launcher placement unless `-EziKeepPlacement YES` (to test the restart).
    /// Sample threads sit at fixed fractions of the screen.
    public static func useFakeBackend(arguments: [String] = ProcessInfo.processInfo.arguments, screenId: String) {
        guard let runtime = EziComments.runtime else { return }
        func value(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        if value("-EziKeepDrafts") != "YES" { runtime.draftStore.deleteAll() }
        if value("-EziKeepPlacement") != "YES" { runtime.placement.reset() }
        var options = FakeReviewBackend.Options()
        options.signedIn = value("-EziFakeSignedIn") != "NO"
        options.createError = value("-EziFakeCreateError").flatMap(error(named:))
        options.expireOnFirstCreate = value("-EziFakeExpireOnPost") == "YES"
        options.latency = value("-EziFakeLatency").flatMap(TimeInterval.init) ?? 0
        switch value("-EziFakeGoogle") {
        case "on": options.offersGoogle = true
        case "cancelled": options.offersGoogle = true; options.googleError = .cancelled
        case "refused": options.offersGoogle = true; options.googleError = .refused
        default: break
        }
        let anchors = SampleAnchors(
            first: .point(Fraction(x: 0.85, y: 0.2)),
            second: .region(RegionRect(fx: 0.05, fy: 0.42, fw: 0.9, fh: 0.07)),
            third: .point(Fraction(x: 0.88, y: 0.32))
        )
        let threads = value("-EziFakeThreads") == "none" ? [] : sampleThreads(anchors: anchors, screenId: screenId, appId: AppInfo.current().appId)
        runtime.backendOverride = FakeReviewBackend(options: options, threads: threads)
    }

    /// Captures the current screen and opens `stateId` with fixture data. `elements` are the
    /// host's element frames in window points (`plan`, `visa`, `receipt`, `promo`, `sum`), so
    /// pins land on the same elements as in the mockups. Returns false for an unknown state.
    @discardableResult
    public static func present(_ stateId: String, elements: [String: CGRect]) -> Bool {
        guard stateIds.contains(stateId),
              let runtime = EziComments.runtime,
              let scene = runtime.activeScene(),
              let captured = runtime.makeSession(windows: ScreenCapture.hostWindows(scene.windows))
        else { return false }
        let parts = stateId.split(separator: ".", maxSplits: 1).map(String.init)
        let state = parts[0]
        let variant = parts.count > 1 ? parts[1] : ""
        if state == "launcher-moved" {
            // The live host with the launcher dragged to the middle of the leading edge.
            guard let launcher = runtime.launcher else { return false }
            launcher.use(ChromePlacement(launcher: CGPoint(x: 0, y: 0.45)))
            return true
        }
        let window = captured.capture?.windowFrame ?? captured.windowFrame
        let locate = Locator(elements: elements, window: window)

        let session = gallerySession(captured, state: state, variant: variant)
        let anchors = SampleAnchors(
            first: .point(locate.point("plan", 0.9, 0.32)),
            second: .region(locate.region("promo", -0.01, -0.12, 1.02, 1.24)),
            third: .point(locate.point("visa", 0.93, 0.5))
        )
        let app = AppInfo.current()
        var threads = sampleThreads(
            anchors: anchors, screenId: session.screenId, appId: app.appId, deletedAuthor: state == "deleted-author",
            formerMember: state == "former-member"
        )
        var options = FakeReviewBackend.Options()
        options.screenshotCapture = !(state == "capture-unavailable" && variant == "off")

        let draftRegion = locate.region("sum", -0.015, -0.1, 1.03, 1.2)
        let regionDraft = Draft(point: Fraction(x: draftRegion.fx, y: draftRegion.fy), region: draftRegion)
        var typedDraft = regionDraft
        typedDraft.text = Samples.draft

        let placement = ChromePlacement()
        let model = ReviewModel(
            session: session,
            backend: FakeReviewBackend(options: options, threads: threads),
            app: app,
            placement: placement,
            hintFlag: .inMemory(shown: true),
            announce: { _ in }
        )
        model.onClose = { EziComments.hide() }
        let signedIn = AuthState.signedIn(WidgetSession(
            project: .init(id: "proj_fieldbook", name: "Fieldbook", screenshotCapture: options.screenshotCapture),
            user: Author(id: "user_dana", displayName: "Dana Ito"),
            access: .allowed
        ))
        let items = threads.map(ScreenThreadListItem.init)
        model.preset(auth: signedIn, threads: items, listLoad: .loaded)

        switch state {
        case "review":
            break
        case "signed-out-canvas":
            model.preset(auth: .signedOut, threads: [], listLoad: .idle)
            if variant == "sign-in" {
                model.preset(barStep: .email(reauth: false))
                model.email = "dana@exam"
                model.focusedField = .email
            }
        case "comment-mode":
            model.preset(commentMode: true, toast: .modeHint)
        case "placing-pin":
            model.preset(commentMode: true)
            model.touch = CanvasTouch(point: locate.point("receipt", 0.74, 0.55))
        case "drawing-region":
            model.preset(commentMode: true)
            model.touch = CanvasTouch(point: locate.point("sum", 1.015, 1.1), drawing: draftRegion)
        case "draft-adjust":
            model.preset(commentMode: true, draft: regionDraft)
            if variant == "tap" {
                model.preset(selectedCorner: .bottomTrailing, toast: .cornerSelected)
            } else {
                model.touch = CanvasTouch(point: locate.point("sum", 1.015, 1.1))
            }
        case "composer-idle":
            model.preset(auth: .signedOut, threads: [], commentMode: true, draft: regionDraft, listLoad: .idle)
        case "composer-typing":
            model.preset(auth: .signedOut, threads: [], commentMode: true, draft: typedDraft, listLoad: .idle)
            model.focusedField = .comment
        case "sign-in-email":
            model.preset(auth: .signedOut, threads: [], commentMode: true, draft: typedDraft, barStep: .email(reauth: false), listLoad: .idle)
            model.email = "dana@exam"
            model.focusedField = .email
        case "google-sign-in", "google-waiting", "google-error":
            let notice: GoogleNotice? = state != "google-error" ? nil : variant == "refused" ? .refused : .cancelled
            model.preset(
                auth: .signedOut, threads: [], commentMode: true, draft: typedDraft, barStep: .email(reauth: false),
                listLoad: .idle, offersGoogle: true, isWaitingForGoogle: state == "google-waiting", googleNotice: notice
            )
        case "sign-in-code":
            model.preset(
                auth: .signedOut, threads: [], commentMode: true, draft: typedDraft,
                barStep: .code(email: "dana@example.com"), listLoad: .idle, resendAvailableAt: Date().addingTimeInterval(52)
            )
            model.focusedField = .code
        case "posting", "upload-failed":
            let posted = postedThread(at: draftRegion, screenId: session.screenId, appId: app.appId)
            threads.append(posted)
            model.preset(
                threads: threads.map(ScreenThreadListItem.init),
                uploads: [posted.id: state == "posting" ? .uploading : .failed],
                toast: state == "posting" ? .posted : .uploadFailed(threadId: posted.id)
            )
        case "thread-card":
            model.preset(openThread: threads[1])
            if variant == "keyboard" {
                model.replyText = Samples.reply
                model.focusedField = .reply
            }
        case "deleted-author", "former-member":
            if variant == "list" {
                model.preset(listOpen: true, openThread: nil)
            } else {
                model.preset(openThread: threads[1])
            }
        case "thread-list":
            switch variant {
            case "empty": model.preset(threads: [], listOpen: true)
            case "loading": model.preset(threads: [], listLoad: .loading, listOpen: true)
            default: model.preset(listOpen: true, openThread: nil)
            }
        case "discard":
            model.preset(commentMode: true, draft: typedDraft)
            model.confirmingDiscard = true
        case "capture-unavailable":
            switch variant {
            case "off":
                model.preset(commentMode: true, draft: regionDraft)
            case "private":
                model.preset(threads: [], commentMode: true, draft: Draft(point: Fraction(x: 0.5, y: 0.55)))
            default:
                model.preset(threads: [], commentMode: true, draft: Draft(point: Fraction(x: 0.5, y: 0.62)))
            }
        case "read-only":
            model.preset(draft: typedDraft, notice: .readOnly, blockedBy: .readOnly)
        case "add-on-required":
            model.preset(draft: typedDraft, notice: .addOnRequired, blockedBy: .addOnRequired)
        case "app-not-allowed":
            model.preset(draft: typedDraft, notice: .appNotAllowed, blockedBy: .appNotAllowed)
        case "auth-expired":
            model.preset(auth: .signedOut, threads: [], commentMode: true, draft: typedDraft, barStep: .email(reauth: true), listLoad: .idle)
            model.email = "dana@example.com"
        case "sign-out-failed":
            model.preset(auth: .signedOut, threads: [], listLoad: .idle, toast: .signOutFailed)
        case "offline":
            if variant == "post" {
                model.preset(draft: typedDraft, notice: .offline)
            } else {
                model.preset(threads: [], listLoad: .failed, toast: .listFailed)
            }
        case "large-text":
            model.preset(commentMode: true, draft: typedDraft)
            model.focusedField = .comment
        case "zoomed-placing", "zoomed-typing":
            let point = locate.point("plan", 0.13, 0.67)
            model.geometry = zoomGeometry(model.geometry, focus: locate.point("plan", 0.2, 0.78), zoom: 2.5, at: CGPoint(x: 0.45, y: 0.42))
            if state == "zoomed-typing" {
                model.preset(commentMode: true, draft: Draft(point: point, text: "The seat count is too faint at this size."))
                model.focusedField = .comment
            } else {
                model.preset(commentMode: true)
                model.touch = CanvasTouch(point: point)
            }
        case "tablet-zoomed-hover":
            model.geometry = zoomGeometry(model.geometry, focus: locate.point("plan", 0.75, 0.5), zoom: 2, at: CGPoint(x: 0.5, y: 0.42))
            model.hoveredThreadId = threads.first?.id
        case "tablet-hardware-keyboard":
            model.preset(commentMode: true, draft: typedDraft)
            model.focusedField = .comment
        case "tablet-hover":
            if variant == "crosshair" {
                model.preset(commentMode: true)
                model.touch = CanvasTouch(point: locate.point("receipt", 0.7, 0.5), isPointer: true)
            } else {
                model.hoveredThreadId = threads.first?.id
            }
        case "capsule-moved":
            placement.moveCapsule(CGPoint(x: 0, y: 0.42))
            model.showsCapsuleLifted = variant == "dragging"
        case "capsule-collapsed":
            placement.setCollapsed(true)
        case "capsule-collapsed-moved":
            placement.setCollapsed(true)
            placement.moveMark(CGPoint(x: 0, y: 0.5))
        case "capsule-keyboard":
            placement.moveCapsule(CGPoint(x: 0, y: 0.86))
            model.preset(commentMode: true, draft: typedDraft)
            model.focusedField = .comment
        case "capsule-narrow":
            if variant == "signed-in" {
                model.preset(commentMode: true)
            } else {
                model.preset(auth: .signedOut, threads: [], listLoad: .idle)
            }
        default:
            return false
        }
        runtime.present(model, in: scene, start: false)
        return true
    }

    // MARK: Fixtures

    private enum Samples {
        static let draft = "Show the tax line above the total, so $40.00 is not a surprise at Pay."
        static let reply = "Optional works. Could the field also collapse until tapped?"
    }

    enum SampleAnchor {
        case point(Fraction)
        case region(RegionRect)

        var anchor: (ScreenPoint, RegionRect?) {
            switch self {
            case let .point(point): return (ScreenPoint(fx: point.x, fy: point.y), nil)
            case let .region(region): return (ScreenPoint(fx: region.fx, fy: region.fy), region)
            }
        }
    }

    struct SampleAnchors {
        let first: SampleAnchor
        let second: SampleAnchor
        let third: SampleAnchor
    }

    private struct Locator {
        let elements: [String: CGRect]
        let window: CGRect

        func point(_ name: String, _ fx: Double, _ fy: Double) -> Fraction {
            guard let rect = elements[name], window.width > 0, window.height > 0 else { return Fraction(x: fx, y: fy).clamped }
            return Fraction(
                x: Double((rect.minX + CGFloat(fx) * rect.width - window.minX) / window.width),
                y: Double((rect.minY + CGFloat(fy) * rect.height - window.minY) / window.height)
            ).clamped
        }

        func region(_ name: String, _ fx: Double, _ fy: Double, _ fw: Double, _ fh: Double) -> RegionRect {
            let start = point(name, fx, fy)
            let end = point(name, fx + fw, fy + fh)
            return RegionMath.region(from: start, to: end)
        }
    }

    private static func error(named name: String) -> EziError? {
        switch name {
        case "readOnly": return .readOnly
        case "addOnRequired": return .addOnRequired(addOn: "ios-native")
        case "appNotAllowed": return .appNotAllowed
        case "offline": return .network
        default: return nil
        }
    }

    /// The fixture session: the real capture, or none for the capture-unavailable states.
    private static func gallerySession(_ captured: CaptureSession, state: String, variant: String) -> CaptureSession {
        guard state == "capture-unavailable", variant != "off" else { return captured }
        captured.deleteCaptureFile()
        return CaptureSession(
            id: captured.id,
            screenId: captured.screenId,
            device: captured.device,
            capture: nil,
            skipReason: variant == "private" ? .hostDeclined : .failed,
            hintResolver: captured.hintResolver,
            cache: CaptureCache.standard(),
            windowFrame: captured.windowFrame
        )
    }

    private static func zoomGeometry(_ geometry: ImageGeometry, focus: Fraction, zoom: CGFloat, at screen: CGPoint) -> ImageGeometry {
        let point = CGPoint(
            x: geometry.frame.minX + geometry.frame.width * screen.x,
            y: geometry.frame.minY + geometry.frame.height * screen.y
        )
        return geometry.zoomed(to: zoom, keeping: focus, at: point)
    }

    /// The mockups' three threads. With `deletedAuthor`, a deleted account opened the second
    /// thread and wrote its first reply ("Deleted user"), and a member answered after.
    static func sampleThreads(
        anchors: SampleAnchors, screenId: String, appId: String, now: Date = Date(), deletedAuthor: Bool = false,
        formerMember: Bool = false
    ) -> [ScreenThreadView] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int) -> String {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: today) ?? today
            let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
            return FakeReviewBackend.iso(min(date, now))
        }
        let dana = Author(id: "user_dana", displayName: "Dana Ito")
        let alex = Author(id: "user_alex", displayName: "Alex Morgan")
        let sam = Author(id: "user_sam", displayName: "Sam Ortiz")
        let deleted = Author(id: "user_deleted", displayName: "Deleted user", deleted: true)
        let jane = Author(id: "user_jane", displayName: "Jane Doe", formerMember: true)
        let blake = Author(id: "user_blake", displayName: "Blake Lee", formerMember: true)
        func thread(_ id: String, _ author: Author, _ created: String, _ anchor: SampleAnchor, status: ThreadStatus,
                    _ text: String, replies: [(Author, String, String)],
                    decorate: (Int, ThreadComment) -> ThreadComment = { $1 }) -> ScreenThreadView {
            let (point, region) = anchor.anchor
            let comments = [ThreadComment(id: "\(id)_c0", author: author, text: text, attachments: [], agent: nil, createdAt: created)]
                + replies.enumerated().map { index, reply in
                    decorate(index, ThreadComment(id: "\(id)_c\(index + 1)", author: reply.0, text: reply.2, attachments: [], agent: nil, createdAt: reply.1))
                }
            return ScreenThreadView(
                id: id,
                pageKey: "app:ios:\(appId):\(screenId)",
                target: ScreenTarget(appId: appId, screenId: screenId, appVersion: "3.2", build: "418"),
                screenAnchor: ScreenAnchor(
                    point: point, region: region, viewHint: nil,
                    device: DeviceContext(viewportW: 390, viewportH: 844, scale: 3, osVersion: "26.5", deviceModel: "iPhone17,5")
                ),
                status: status,
                lifecycle: status == .resolved ? .resolved : .open,
                commentCount: comments.count,
                createdBy: author,
                createdAt: created,
                updatedAt: comments.last?.createdAt ?? created,
                lastActivityAt: comments.last?.createdAt ?? created,
                externalLinks: [],
                comments: comments,
                resolvedBy: status == .resolved ? alex : nil,
                resolvedAt: status == .resolved ? comments.last?.createdAt : nil,
                approval: nil,
                claim: nil,
                fix: nil,
                provenance: nil,
                viewer: ThreadViewer(canDelete: false, canApprove: false)
            )
        }
        // Numbers follow creation order, so the oldest thread is pin 1 (as in the mockups).
        let older = -max(2, (calendar.component(.weekday, from: now) + 5) % 7)
        return [
            thread("thr_1", dana, at(older, 9, 12), anchors.first, status: .open,
                   "The price and the seat count compete. Make $40.00 the only bold line.", replies: []),
            formerMember
                // As the member departure mockup draws it: the service reset the approval when Jane
                // left, an admin hid Blake's reply (redacted, as reviewers receive it), and a member
                // answered after.
                ? thread("thr_2", jane, at(-1, 15, 30), anchors.second, status: .open,
                         "The receipt email field cuts off long addresses.",
                         replies: [
                             (alex, at(0, 0, 30), "Approval reset: Jane Doe is no longer a member"),
                             (blake, at(-1, 16, 0), "Hidden by an admin"),
                             (alex, at(0, 0, 40), "Fixed in 3.2 (418)."),
                         ],
                         decorate: { index, comment in
                             var comment = comment
                             if index == 0 { comment.system = ThreadComment.SystemLine(kind: "approval_reset") }
                             if index == 1 { comment.hidden = ThreadComment.Marker(at: comment.createdAt) }
                             return comment
                         })
                : deletedAuthor
                ? thread("thr_2", deleted, at(-1, 15, 30), anchors.second, status: .open,
                         "The receipt email field cuts off long addresses.",
                         replies: [(deleted, at(-1, 15, 30), "Same on the tablet layout."), (alex, at(0, 0, 40), "Fixed in 3.2 (418).")])
                : thread("thr_2", alex, at(-1, 15, 30), anchors.second, status: .open,
                         "The promo code placeholder reads as if a code is already filled in.",
                         replies: [(dana, at(0, 0, 40), "Agreed. A lighter grey and the word Optional would fix it.")]),
            thread("thr_3", sam, at(0, 0, 50), anchors.third, status: .resolved,
                   "The chevron on the card row is hard to see in dark mode.",
                   replies: [(alex, at(0, 0, 55), "Fixed in 3.2 (418).")]),
        ].sorted { $0.createdAt < $1.createdAt }
    }

    private static func postedThread(at region: RegionRect, screenId: String, appId: String) -> ScreenThreadView {
        let base = sampleThreads(
            anchors: SampleAnchors(first: .point(Fraction(x: region.fx, y: region.fy)), second: .region(region), third: .region(region)),
            screenId: screenId, appId: appId
        )[2]
        let now = FakeReviewBackend.iso(Date())
        return ScreenThreadView(
            id: "thr_4", pageKey: base.pageKey, target: base.target,
            screenAnchor: ScreenAnchor(point: ScreenPoint(fx: region.fx, fy: region.fy), region: region, viewHint: nil, device: base.screenAnchor.device),
            status: .open, lifecycle: .open, commentCount: 1, createdBy: base.createdBy, createdAt: now, updatedAt: now,
            lastActivityAt: now, externalLinks: [], comments: base.comments, resolvedBy: nil, resolvedAt: nil, approval: nil,
            claim: nil, fix: nil, provenance: nil, viewer: base.viewer
        )
    }
}
#endif
