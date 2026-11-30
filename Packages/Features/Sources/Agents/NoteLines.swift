import CoreUI
import SwiftUI

/// What the transcript's system notes say, in words (v6): sentences, never a raw code.
enum NoteWords {
    /// "You stopped it mid-turn · What should it do instead?" for your own stop; anything else says why.
    static func interrupted(_ reason: String) -> String {
        let r = reason.lowercased()
        if r.isEmpty || ["user", "cancelled", "canceled", "stopped", "esc", "interrupt", "interrupted", "user_cancelled"].contains(r) {
            return "You stopped it mid-turn · What should it do instead?"
        }
        return "Interrupted · \(AgentWords.reasonWords(reason))"
    }

    enum Look: Equatable {
        case line(symbol: String, text: String)
        case notice(tone: ThreadTone, symbol: String, title: String, text: String)
        case compacted
    }

    /// How one `note` entry reads: a centred line, a notice well, or the compact divider.
    static func look(type: String, detail: String, at: Date = Date()) -> Look {
        let t = type.lowercased()
        let time = at.formatted(date: .omitted, time: .shortened)
        if t.contains("compact") { return .compacted }
        if t == "mode_changed" {
            return .line(symbol: "shield", text: detail.isEmpty ? "Mode changed" : "Switched to \(detail)")
        }
        if t.contains("model") {
            return .line(symbol: "sparkles", text: detail.isEmpty ? "Model changed" : "Switched to \(detail)")
        }
        if t.contains("rewind") || t.contains("revert") {
            return .line(symbol: "arrow.counterclockwise", text: detail.isEmpty ? "Rewound to before this message" : detail)
        }
        if t.contains("rate_limit") || t.contains("usage_limit") || t.contains("usage limit") {
            return .notice(
                tone: .bad, symbol: "pause", title: "Usage limit reached.",
                text: detail.isEmpty ? "Use another account, or wait for it to reset." : detail)
        }
        if t.contains("retry") || t.contains("busy") || t.contains("overload") {
            return .notice(
                tone: .warn, symbol: "arrow.clockwise", title: "The provider is busy.",
                text: detail.isEmpty ? "Trying again shortly." : detail)
        }
        if t.contains("hook") {
            return .line(symbol: "shield", text: detail.isEmpty ? "A hook blocked this step" : "A hook blocked this step · \(detail)")
        }
        if t.contains("denied") {
            return .line(symbol: "xmark", text: detail.isEmpty ? "You denied this step" : "You denied · \(detail)")
        }
        if t.contains("resum") || t.contains("woke") {
            return .line(symbol: "arrow.clockwise", text: "Woke up · \(time) · the conversation carried on")
        }
        return .line(symbol: "info.circle", text: detail.isEmpty ? ConversationWords.words(type) : "\(ConversationWords.words(type)): \(detail)")
    }
}

/// A note in the column, drawn by what it is.
struct NoteLine: View {
    let type: String
    let detail: String
    let at: Date

    var body: some View {
        switch NoteWords.look(type: type, detail: detail, at: at) {
        case .line(let symbol, let text): SystemLine(symbol: symbol, text: text)
        case .notice(let tone, let symbol, let title, let text): ThreadNotice(symbol: symbol, tone: tone, title: title, text: text)
        case .compacted: CompactedDivider(detail: detail)
        }
    }
}

/// "Earlier conversation compacted" with the summary the AI kept in a card under it (`compacted.png`).
struct CompactedDivider: View {
    let detail: String
    @State private var shown = true

    var body: some View {
        VStack(spacing: 10) {
            Button {
                shown.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                    Text("Earlier conversation compacted").foregroundStyle(ThreadInk.ink2)
                    if !detail.isEmpty { Text("·").foregroundStyle(ThreadInk.ink3) }
                    Text(shown ? "Hide summary" : "Show summary").foregroundStyle(ThreadInk.ink3)
                }
                .coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink3)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(ThreadInk.raise, in: coreShape(9))
            }
            .buttonStyle(.plain).help(shown ? "Hide what the AI kept" : "Show what the AI kept")
            .frame(maxWidth: .infinity, alignment: .center)
            if shown, !detail.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Summary kept").coreFont(size: ThreadText.ui, weight: .semibold).foregroundStyle(ThreadInk.ink)
                    Text(detail).coreFont(size: ThreadText.ui + 1).foregroundStyle(ThreadInk.ink2).lineSpacing(4)
                        .textSelection(.enabled)
                }
                .threadCard()
            }
        }
        .accessibilityElement(children: .contain)
    }
}
