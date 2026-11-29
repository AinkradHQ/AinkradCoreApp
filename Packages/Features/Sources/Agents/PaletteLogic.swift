import CoreUI
import Foundation

/// What a palette row does when it is chosen.
enum PaletteAction: Equatable {
    case openSession(String)
    /// Opens the session and brings one of its entries into view.
    case showEntry(session: String, seq: Int64)
    case newSession, openInbox, copyTranscript
}

struct PaletteItem: Identifiable, Equatable {
    let id: String
    let group: String
    let title: String
    let detail: String
    let symbol: String
    var key: String?
    var tone: Tone?
    let action: PaletteAction
}

/// One session as the palette needs it.
struct PaletteSession: Equatable {
    let id: String
    let title: String
    let project: String?
    let status: String
    let tone: Tone
    let updatedAt: Date
    var urgent = false
}

/// A loaded transcript the palette can search.
struct PaletteTranscript {
    let id: String
    let title: String
    let entries: [TranscriptEntry]
}

/// The ⌘J palette's matching and ranking. Pure, so it is tested without a window.
enum CommandPalette {
    static let groups = (sessions: "AI Sessions", conversations: "In Conversations", actions: "Actions")
    static let sessionLimit = 6
    static let hitLimit = 6
    static let hitsPerSession = 2

    private static let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// How well `text` matches: 0 starts with it, 1 a word starts with it, 2 holds it, nil does not match.
    static func score(_ text: String, _ query: String) -> Int? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return 0 }
        guard let r = text.range(of: q, options: opts) else { return nil }
        if r.lowerBound == text.startIndex { return 0 }
        let before = text[text.index(before: r.lowerBound)]
        return before.isWhitespace || before.isPunctuation ? 1 : 2
    }

    /// The text cut at the first match, for the bold: (before, match, after). Without a match, all of it is "before".
    static func split(_ text: String, _ query: String) -> (String, String, String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let r = text.range(of: q, options: opts) else { return (text, "", "") }
        return (String(text[..<r.lowerBound]), String(text[r]), String(text[r.upperBound...]))
    }

    /// A line around the first match, with "…" where it was cut: “…answers 429 when the rate is over…”.
    static func snippet(_ text: String, _ query: String, before: Int = 28, after: Int = 48) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        let q = query.trimmingCharacters(in: .whitespaces)
        guard let r = flat.range(of: q, options: opts) else { return String(flat.prefix(before + after)) }
        let start = flat.index(r.lowerBound, offsetBy: -before, limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(r.upperBound, offsetBy: after, limitedBy: flat.endIndex) ?? flat.endIndex
        return (start > flat.startIndex ? "…" : "") + flat[start..<end] + (end < flat.endIndex ? "…" : "")
    }

    /// Every row for `query`: sessions by title, hits inside loaded conversations, then the actions. With no query: the
    /// sessions that need you or ran last, and every action.
    static func items(
        _ query: String, sessions: [PaletteSession], transcripts: [PaletteTranscript]
    ) -> [PaletteItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        var out: [PaletteItem] = []
        let found: [(PaletteSession, Int)] = sessions.compactMap { s in
            score(s.title, q).map { (s, $0) } ?? score(s.project ?? "", q).map { (s, $0 + 3) }
        }
        let ranked = found.sorted {
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            if $0.0.urgent != $1.0.urgent { return $0.0.urgent }
            return $0.0.updatedAt > $1.0.updatedAt
        }
        for (s, _) in ranked.prefix(sessionLimit) {
            out.append(
                PaletteItem(
                    id: "s:\(s.id)", group: groups.sessions, title: s.title,
                    detail: [s.project, s.status].compactMap { $0 }.joined(separator: " · "), symbol: "text.cursor",
                    key: "⏎", tone: s.tone, action: .openSession(s.id)))
        }
        if q.count >= 2 { out += conversationHits(q, transcripts) }
        for a in actions where q.isEmpty || score(a.title, q) != nil { out.append(a) }
        return out
    }

    static func conversationHits(_ q: String, _ transcripts: [PaletteTranscript]) -> [PaletteItem] {
        var out: [PaletteItem] = []
        for t in transcripts {
            var turn = 0
            var kept = 0
            let hits = Set(ConversationSearch.hits(t.entries, q))
            for e in t.entries {
                if case .user = e.kind { turn += 1 }
                guard hits.contains(e.seq), kept < hitsPerSession else { continue }
                kept += 1
                out.append(
                    PaletteItem(
                        id: "c:\(t.id):\(e.seq)", group: groups.conversations,
                        title: snippet(ConversationSearch.text(e.kind), q),
                        detail: turn > 0 ? "\(t.title) · turn \(turn)" : t.title, symbol: "list.bullet",
                        action: .showEntry(session: t.id, seq: e.seq)))
                if out.count == hitLimit { return out }
            }
        }
        return out
    }

    static let actions: [PaletteItem] = [
        PaletteItem(
            id: "a:new", group: groups.actions, title: "New AI Session", detail: "", symbol: "plus", key: "⌘N",
            action: .newSession),
        PaletteItem(
            id: "a:inbox", group: groups.actions, title: "Open the Inbox", detail: "", symbol: "tray",
            key: SessionShortcut.inbox.label, action: .openInbox),
        PaletteItem(
            id: "a:copy", group: groups.actions, title: "Copy This Transcript as Markdown", detail: "",
            symbol: "doc.on.doc", key: SessionShortcut.copyTranscript.label, action: .copyTranscript),
    ]
}
