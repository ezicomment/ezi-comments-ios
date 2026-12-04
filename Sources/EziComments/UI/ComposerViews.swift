import SwiftUI
import UIKit

/// What the composer shows: notices and the comment row, or the in-place sign-in steps.
/// The same content sits in the docked bar (compact) and in the pin popover (regular).
struct ComposerContent: View {
    @ObservedObject var model: ReviewModel
    var focus: FocusState<ReviewField?>.Binding
    let showsShortcut: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.barStep {
            case .comment:
                notes
                CommentRow(model: model, focus: focus)
                if showsShortcut {
                    HStack {
                        Spacer()
                        Text(Strings.shortcut)
                            .font(.caption)
                            .foregroundColor(Palette.textSubtle)
                    }
                    .accessibilityHidden(true)
                }
            case let .email(reauth):
                EmailStep(model: model, reauth: reauth)
            case let .code(email):
                CodeStep(model: model, email: email)
            }
        }
    }

    @ViewBuilder
    private var notes: some View {
        if let notice = model.notice ?? model.blockedBy {
            NoticeNote(model: model, notice: notice)
        } else if model.draft != nil {
            if model.session.capture == nil, model.session.skipReason == .hostDeclined {
                NoteView(tone: .neutral, symbol: "eye.slash", message: Strings.skippedText)
            } else if model.session.capture != nil, model.auth.session?.project.screenshotCapture == false {
                NoteView(tone: .info, symbol: "info.circle", title: Strings.captureOffTitle, message: Strings.captureOffBody)
            }
        }
    }
}

/// The note for a refusal or failure, with Copy comment on the read-only state.
struct NoticeNote: View {
    @ObservedObject var model: ReviewModel
    let notice: ReviewNotice

    var body: some View {
        switch notice {
        case .readOnly:
            NoteView(tone: .neutral, symbol: "pause.circle", title: Strings.readOnlyTitle, message: Strings.readOnlyDraft) {
                Button {
                    UIPasteboard.general.string = model.draft?.text ?? model.replyText
                } label: {
                    Label(Strings.copyComment, systemImage: "doc.on.doc")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Palette.text)
                        .padding(.horizontal, 12)
                        .frame(minHeight: Metrics.tap)
                        .overlay(Capsule().stroke(Palette.borderStrong, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ezi.note.copy")
            }
        case .addOnRequired:
            NoteView(tone: .neutral, symbol: "lock", title: Strings.addOnTitle, message: "\(Strings.addOnBody). \(Strings.addOnDraft)")
        case .appNotAllowed:
            NoteView(tone: .neutral, symbol: "xmark.shield", title: Strings.appNotAllowedTitle, message: Strings.appNotAllowedBody(model.app.appId))
        case .offline:
            NoteView(tone: .danger, symbol: "wifi.slash", message: Strings.offlinePost)
        case .rateLimited:
            NoteView(tone: .danger, symbol: "exclamationmark.circle", message: Strings.rateLimited)
        case .forbidden:
            NoteView(tone: .danger, symbol: "exclamationmark.circle", message: Strings.forbidden)
        case .quotaExceeded:
            NoteView(tone: .danger, symbol: "exclamationmark.circle", message: Strings.quotaExceeded)
        case .invalid, .notFound:
            NoteView(tone: .danger, symbol: "exclamationmark.circle", message: Strings.invalidComment)
        }
    }
}

/// Avatar, a field that grows to five lines, then scrolls, and Post. At accessibility text
/// sizes the field takes its own row and Post moves below it.
struct CommentRow: View {
    @ObservedObject var model: ReviewModel
    var focus: FocusState<ReviewField?>.Binding
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .trailing, spacing: 8) {
                field
                postButton
            }
        } else {
            HStack(alignment: .bottom, spacing: 8) {
                who
                field
                postButton
            }
        }
    }

    private var text: Binding<String> {
        Binding(get: { model.draft?.text ?? "" }, set: { model.setDraftText($0) })
    }

    private var who: some View {
        Group {
            if let user = model.auth.session?.user {
                AvatarView(name: user.displayName, size: 32)
            } else {
                Image(systemName: "person")
                    .font(.body)
                    .foregroundColor(Palette.textMuted)
            }
        }
        .frame(width: Metrics.tap, height: Metrics.tap)
        .accessibilityHidden(true)
    }

    private var field: some View {
        VStack(alignment: .trailing, spacing: 2) {
            TextField(Strings.composerPlaceholder, text: text, axis: .vertical)
                // At accessibility sizes one line already fills the bar; more would push Post
                // below the keyboard, so the field scrolls its own text instead.
                .lineLimit(typeSize.isAccessibilitySize ? 1...1 : 1...5)
                .font(.body)
                .foregroundColor(Palette.text)
                .focused(focus, equals: .comment)
                .disabled(model.blockedBy != nil)
                .padding(.horizontal, typeSize.isAccessibilitySize ? 14 : 16)
                .padding(.vertical, 10)
                .frame(minHeight: Metrics.tap)
                .modifier(FieldChrome(focused: focus.wrappedValue == .comment, invalid: overLimit))
                .accessibilityLabel(Text(Strings.composerLabel))
                .accessibilityHint(Text(model.capturesScreenshot ? Strings.composerHint : ""))
                .accessibilityIdentifier("ezi.composer.field")
            if let draft = model.draft, draft.text.count > ReviewModel.maxTextLength * 9 / 10 {
                Text(Strings.characterCount(draft.text.count, ReviewModel.maxTextLength))
                    .font(.caption)
                    .foregroundColor(overLimit ? Palette.danger : Palette.textSubtle)
            }
        }
    }

    private var overLimit: Bool { (model.draft?.text.count ?? 0) > ReviewModel.maxTextLength }

    private var postButton: some View {
        Button {
            Task { await model.post() }
        } label: {
            if model.isPosting {
                Text(Strings.posting)
            } else {
                Text(model.notice == .offline ? Strings.retry : Strings.post)
            }
        }
        .buttonStyle(PrimaryButtonStyle(enabled: model.canPost))
        .disabled(!model.canPost)
        .keyboardShortcut(.return, modifiers: .command)
        .pointerHover()
        .accessibilityIdentifier("ezi.composer.post")
    }
}

/// The just-in-time email step, in place of the comment row; the draft stays on screen.
struct EmailStep: View {
    @ObservedObject var model: ReviewModel
    let reauth: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                BrandMark(size: 26)
                Text(reauth ? Strings.reauthTitle : model.draft == nil ? Strings.capsuleSignIn : Strings.signInTitle)
                    .font(.headline)
                    .foregroundColor(Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if model.draft == nil {
                    Button {
                        model.cancelSignIn()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundColor(Palette.textMuted)
                            .frame(width: Metrics.tap, height: Metrics.tap)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(Strings.close))
                    .accessibilityIdentifier("ezi.signin.close")
                }
            }
            Text(reauth ? Strings.reauthBody : Strings.signInBody)
                .font(.footnote)
                .foregroundColor(Palette.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            SignInTextField(
                kind: .email,
                text: model.email,
                placeholder: Strings.emailPlaceholder,
                accessibilityLabel: Strings.emailLabel,
                accessibilityIdentifier: "ezi.signin.email",
                isFocused: model.focusedField == .email,
                onChange: { model.email = $0 },
                onFocusChange: { focused in
                    if focused { model.focusedField = .email } else if model.focusedField == .email { model.focusedField = nil }
                },
                onSubmit: { Task { await model.sendCode() } }
            )
            .padding(.horizontal, 16)
            .frame(minHeight: Metrics.tap)
            // A popover proposes no height; without this the UIKit field would take it all.
            .fixedSize(horizontal: false, vertical: true)
            .modifier(FieldChrome(focused: model.focusedField == .email, invalid: model.signInError != nil))
            if let error = model.signInError {
                Text(error)
                    .font(.footnote)
                    .foregroundColor(Palette.danger)
                    .accessibilityIdentifier("ezi.signin.error")
            }
            HStack(spacing: 8) {
                if let draft = model.draft {
                    KeptDraft(model: model, text: draft.text)
                } else {
                    Spacer(minLength: 0)
                }
                Button {
                    Task { await model.sendCode() }
                } label: {
                    Text(Strings.sendCode).lineLimit(1)
                }
                .buttonStyle(PrimaryButtonStyle(enabled: canSend))
                .disabled(!canSend)
                .accessibilityIdentifier("ezi.signin.send")
            }
        }
    }

    private var canSend: Bool {
        !model.isSigningIn && !model.email.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// The 6-digit code: six cells over one one-time-code field; pasting works and the last
/// digit submits, then the kept draft posts.
struct CodeStep: View {
    @ObservedObject var model: ReviewModel
    let email: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                BrandMark(size: 26)
                Text(Strings.codeTitle)
                    .font(.headline)
                    .foregroundColor(Palette.text)
                    .accessibilityAddTraits(.isHeader)
            }
            codeBody
                .font(.footnote)
                .foregroundColor(Palette.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            cells
            if let error = model.signInError {
                Text(error)
                    .font(.footnote)
                    .foregroundColor(Palette.danger)
                    .accessibilityIdentifier("ezi.signin.error")
            }
            HStack {
                Button {
                    model.useAnotherEmail()
                } label: {
                    Text(Strings.useAnotherEmail)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Palette.accentText)
                        .frame(minHeight: Metrics.tap)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ezi.signin.anotherEmail")
                Spacer(minLength: 8)
                resend
            }
            if let draft = model.draft {
                KeptDraft(model: model, text: draft.text)
            }
        }
    }

    private var codeBody: Text {
        let parts = Strings.codeBody("\u{1}").components(separatedBy: "\u{1}")
        return Text(parts.first ?? "") + Text(email).fontWeight(.semibold).foregroundColor(Palette.text) + Text(parts.dropFirst().joined())
    }

    private var cells: some View {
        let digits = Array(model.code)
        return ZStack {
            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { index in
                    let current = model.focusedField == .code && index == min(digits.count, 5)
                    Text(index < digits.count ? String(digits[index]) : "")
                        .font(.system(size: 24, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(Palette.text)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .modifier(FieldChrome(focused: current, invalid: model.signInError != nil, radius: 12))
                }
            }
            .accessibilityHidden(true)
            SignInTextField(
                kind: .oneTimeCode,
                text: model.code,
                placeholder: "",
                accessibilityLabel: Strings.codeLabel,
                accessibilityIdentifier: "ezi.signin.code",
                isFocused: model.focusedField == .code,
                onChange: { model.setCode($0) },
                onFocusChange: { focused in
                    if focused { model.focusedField = .code } else if model.focusedField == .code { model.focusedField = nil }
                },
                onSubmit: { Task { await model.submitCode() } }
            )
            .frame(height: 52)
        }
    }

    private var resend: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = Int(((model.resendAvailableAt ?? .distantPast).timeIntervalSince(context.date)).rounded(.up))
            if remaining > 0 {
                Text(Strings.resendIn(remaining))
                    .font(.footnote)
                    .foregroundColor(Palette.textMuted)
                    .monospacedDigit()
            } else {
                Button {
                    Task { await model.resendCode() }
                } label: {
                    Text(Strings.resend)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Palette.accentText)
                        .frame(minHeight: Metrics.tap)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The kept draft under the sign-in steps; tapping it returns to the comment to edit it.
struct KeptDraft: View {
    @ObservedObject var model: ReviewModel
    let text: String

    var body: some View {
        Button {
            model.cancelSignIn()
        } label: {
            HStack(spacing: 8) {
                PinMini(number: nil, resolved: false, draft: true)
                Text("“\(text.replacingOccurrences(of: "\n", with: " "))”")
                    .font(.footnote)
                    .foregroundColor(Palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, minHeight: Metrics.tap, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(Strings.draftKept))
        .accessibilityIdentifier("ezi.signin.kept")
    }
}
