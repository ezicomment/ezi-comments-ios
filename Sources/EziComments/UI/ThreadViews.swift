import SwiftUI
import UIKit

/// The thread of a pin: header, the comment and its replies, and the same reply bar as the
/// composer. Phone: inside the nonmodal sheet; tablet: inside the pin popover.
struct ThreadCardContent: View {
    @ObservedObject var model: ReviewModel
    let thread: ScreenThreadListItem
    var focus: FocusState<ReviewField?>.Binding
    let maxBodyHeight: CGFloat
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            discussion
            if let notice = model.replyNotice {
                NoticeNote(model: model, notice: notice)
            }
            replyRow
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ezi.card")
        .accessibilityAction(named: Text(Strings.actionNext)) { move(1) }
        .accessibilityAction(named: Text(Strings.actionPrevious)) { move(-1) }
        .onAppear { titleFocused = true }
    }

    private var number: Int { model.number(of: thread.id) ?? 0 }
    private var resolved: Bool { thread.status == .resolved }

    private var header: some View {
        HStack(spacing: 10) {
            PinMini(number: number, resolved: resolved)
            VStack(alignment: .leading, spacing: 0) {
                AuthorNameText(author: thread.createdBy)
                Text("\(TimeLabel.short(thread.createdAt)) · \(position)")
                    .font(.caption)
                    .foregroundColor(Palette.textSubtle)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($titleFocused)
            Spacer(minLength: 4)
            StatusChip(resolved: resolved)
            Button {
                model.closeThread()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundColor(Palette.textMuted)
                    .frame(width: Metrics.tap, height: Metrics.tap)
            }
            .buttonStyle(.plain)
            .pointerHover()
            .accessibilityLabel(Text(Strings.close))
            .accessibilityIdentifier("ezi.card.close")
        }
    }

    private var position: String {
        let list = model.visibleThreads
        let index = (list.firstIndex { $0.id == thread.id } ?? 0) + 1
        return Strings.position(index, list.count)
    }

    private var comments: [ThreadComment] {
        model.openThread?.id == thread.id ? model.openThread?.comments ?? [] : []
    }

    private var discussion: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if comments.first?.hidden != nil {
                        HiddenCommentRow()
                    } else {
                        Text(comments.first?.text ?? thread.rootComment?.text ?? "")
                            .font(.body)
                            .foregroundColor(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    ForEach(comments.dropFirst(), id: \.id) { comment in
                        Group {
                            if comment.system?.kind == systemKindApprovalReset {
                                EventLineView(text: comment.text, time: TimeLabel.short(comment.createdAt))
                            } else {
                                ReplyRowView(comment: comment)
                            }
                        }
                        .id(comment.id)
                    }
                    switch model.threadLoad {
                    case .loading where comments.isEmpty && thread.commentCount > 1:
                        ProgressView().frame(maxWidth: .infinity)
                    case .failed:
                        HStack {
                            Text(Strings.threadLoadFailed)
                                .font(.footnote)
                                .foregroundColor(Palette.danger)
                            Button(Strings.retry) { Task { await model.openThread(thread.id) } }
                                .font(.footnote.weight(.semibold))
                                .frame(minHeight: Metrics.tap)
                        }
                    default:
                        EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: maxBodyHeight)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: comments.count) { _ in
                if let last = comments.last { withAnimation { reader.scrollTo(last.id, anchor: .bottom) } }
            }
            .onChange(of: focus.wrappedValue) { field in
                if field == .reply, let last = comments.last { reader.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.5,
                          abs(value.translation.width) > 60 else { return }
                    move(value.translation.width < 0 ? 1 : -1)
                }
        )
    }

    private func move(_ offset: Int) {
        guard let next = model.neighbour(of: thread.id, offset: offset) else { return }
        Task { await model.openThread(next) }
    }

    private var replyRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if let user = model.auth.session?.user {
                AvatarView(name: user.displayName, size: 32, deleted: user.deleted)
                    .frame(width: Metrics.tap, height: Metrics.tap)
            }
            TextField(Strings.replyPlaceholder, text: $model.replyText, axis: .vertical)
                .lineLimit(1...5)
                .font(.body)
                .focused(focus, equals: .reply)
                .disabled(model.blockedBy == .readOnly)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: Metrics.tap)
                .modifier(FieldChrome(focused: focus.wrappedValue == .reply))
                .accessibilityIdentifier("ezi.card.replyField")
            Button {
                Task { await model.reply() }
            } label: {
                Text(model.isReplying ? Strings.posting : Strings.post)
            }
            .buttonStyle(PrimaryButtonStyle(enabled: canReply))
            .disabled(!canReply)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityIdentifier("ezi.card.post")
        }
    }

    private var canReply: Bool {
        !model.isReplying && model.blockedBy != .readOnly
            && !model.replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private struct ReplyRowView: View {
    let comment: ThreadComment

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AvatarView(name: comment.author.displayName, deleted: comment.author.deleted)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let agent = comment.agent {
                        Text(agent.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Palette.text)
                    } else {
                        AuthorNameText(author: comment.author)
                    }
                    Text(TimeLabel.short(comment.createdAt))
                        .font(.caption)
                        .foregroundColor(Palette.textSubtle)
                }
                if comment.hidden != nil {
                    HiddenCommentRow()
                        .padding(.top, 2)
                } else {
                    Text(comment.text)
                        .font(.subheadline)
                        .foregroundColor(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The threads of this screen (secondary to the pins): rows, "Show more", the empty,
/// loading and error states, and the account footer with Sign out.
struct ThreadListContent: View {
    @ObservedObject var model: ReviewModel
    let isPanel: Bool
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            rows
            Divider().background(Palette.border)
            footer
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ezi.list")
        .onAppear { titleFocused = true }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.listTitle)
                    .font(.headline)
                    .foregroundColor(Palette.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($titleFocused)
                Text(Strings.listSubtitle(model.session.screenId))
                    .font(.caption)
                    .foregroundColor(Palette.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Toggle(Strings.showResolved, isOn: $model.showResolved)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Palette.accent)
                    .accessibilityIdentifier("ezi.list.showResolved")
                Text(Strings.showResolved)
                    .font(.footnote)
                    .foregroundColor(Palette.textMuted)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
            .fixedSize()
            Button {
                model.closeList()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundColor(Palette.textMuted)
                    .frame(width: Metrics.tap, height: Metrics.tap)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(Strings.close))
            .accessibilityIdentifier("ezi.list.close")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.top, isPanel ? 8 : 2)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var rows: some View {
        let threads = model.visibleThreads
        if model.listLoad == .loading, threads.isEmpty {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(0..<3, id: \.self) { _ in SkeletonRow() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(Strings.listLoading))
        } else if model.listLoad == .failed, threads.isEmpty {
            VStack(spacing: 8) {
                Text(Strings.listErrorTitle).font(.headline).foregroundColor(Palette.text)
                Text(Strings.listErrorBody).font(.subheadline).foregroundColor(Palette.textMuted).multilineTextAlignment(.center)
                Button(Strings.retry) { Task { await model.reloadThreads() } }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: Metrics.tap)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if threads.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "bubble.left").font(.title2).foregroundColor(Palette.textSubtle)
                Text(Strings.listEmptyTitle).font(.headline).foregroundColor(Palette.text).multilineTextAlignment(.center)
                Text(Strings.listEmptyBody).font(.subheadline).foregroundColor(Palette.textMuted).multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(threads, id: \.id) { thread in
                        row(thread)
                        Divider().background(Palette.border)
                    }
                    if model.nextCursor != nil {
                        Button {
                            Task { await model.loadMore() }
                        } label: {
                            Text(Strings.showMore)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(Palette.accentText)
                                .frame(maxWidth: .infinity, minHeight: Metrics.tap)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("ezi.list.showMore")
                    }
                }
            }
            .refreshable { await model.reloadThreads() }
        }
    }

    private func row(_ thread: ScreenThreadListItem) -> some View {
        let number = model.number(of: thread.id) ?? 0
        let resolved = thread.status == .resolved
        let replies = max(0, thread.commentCount - 1)
        return Button {
            Task { await model.openThread(thread.id, keepList: isPanel) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                PinMini(number: number, resolved: resolved)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        AuthorNameText(author: thread.createdBy, font: .footnote)
                            .layoutPriority(1)
                        Text(TimeLabel.short(thread.createdAt))
                            .font(.footnote)
                            .foregroundColor(Palette.textMuted)
                            .fixedSize()
                        Spacer(minLength: 4)
                        StatusChip(resolved: resolved)
                    }
                    Text(thread.rootComment?.text ?? "")
                        .font(.subheadline)
                        .foregroundColor(Palette.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if replies > 0 {
                        Text(Strings.repliesText(replies))
                            .font(.caption)
                            .foregroundColor(Palette.textSubtle)
                            .padding(.top, 2)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(model.openThreadId == thread.id ? Palette.accentSoft : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(Strings.pinLabel(number, Strings.authorLabel(thread.createdBy), resolved: resolved, replies: replies)
            + ". " + (thread.rootComment?.text ?? "")))
        .accessibilityIdentifier("ezi.list.row.\(number)")
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let user = model.auth.session?.user {
                AvatarView(name: user.displayName, deleted: user.deleted)
                Text(Strings.signedInAs(user.displayName))
                    .font(.footnote)
                    .foregroundColor(Palette.textMuted)
                    .lineLimit(1)
            } else {
                Text(Strings.notSignedIn).font(.footnote).foregroundColor(Palette.textMuted)
            }
            Spacer()
            Button {
                Task { await model.signOut() }
            } label: {
                Text(Strings.signOut)
                    .font(.body.weight(.semibold))
                    .foregroundColor(Palette.accentText)
                    .frame(minHeight: Metrics.tap)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ezi.list.signOut")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// A placeholder list row (pin and two text lines) while the first page loads.
private struct SkeletonRow: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(Palette.surfaceSunken).frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(Palette.surfaceSunken).frame(width: 120, height: 8)
                Capsule().fill(Palette.surfaceSunken).frame(height: 8)
                Capsule().fill(Palette.surfaceSunken).frame(width: 180, height: 8)
            }
        }
    }
}
