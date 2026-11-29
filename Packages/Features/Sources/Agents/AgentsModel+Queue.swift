import Foundation

/// A message typed while a turn runs.
public struct QueuedMessage: Identifiable, Equatable, Sendable, Codable {
    public let id: UUID
    public var text: String
    /// Files attached with it; they go with the message.
    public var files: [URL]
    public init(id: UUID = UUID(), text: String, files: [URL] = []) {
        self.id = id
        self.text = text
        self.files = files
    }
}

/// The queue kept on this Mac, so messages typed during a turn survive a relaunch, an update or a crash.
enum QueueStore {
    private static let key = "agents.queued"

    static func save(_ queued: [String: [QueuedMessage]], in defaults: UserDefaults) {
        let live = queued.filter { !$0.value.isEmpty }
        if live.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(live) {
            defaults.set(data, forKey: key)
        }
    }

    static func load(from defaults: UserDefaults) -> [String: [QueuedMessage]] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: [QueuedMessage]].self, from: $0) }
            ?? [:]
    }
}

/// Messages typed during a turn (Ahmed, 2026-11-16: "it should not be sent directly"). As in Claude Code, they wait above
/// the field, where each can be edited, sent now or removed, and go out together as one message when the turn ends.
extension AgentsModel {
    /// Takes the field's words (and attachments) into the queue.
    public func enqueue(_ id: String) {
        let text = (drafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attachments[id] ?? []
        guard !text.isEmpty || !files.isEmpty, text.utf8.count <= Self.messageLimit else { return }
        queueHeld.remove(id)  // a new message is the person asking again
        queued[id, default: []].append(QueuedMessage(text: text, files: files))
        drafts[id] = ""
        attachments[id] = nil
        flushQueues()
    }

    public func removeQueued(_ id: String, _ message: QueuedMessage.ID) {
        queued[id]?.removeAll { $0.id == message }
    }

    /// Back into the field to change it; what was typed there stays, after it.
    public func editQueued(_ id: String, _ message: QueuedMessage.ID) {
        guard let m = queued[id]?.first(where: { $0.id == message }) else { return }
        removeQueued(id, message)
        let typed = drafts[id] ?? ""
        drafts[id] = typed.isEmpty ? m.text : m.text + "\n\n" + typed
        attachments[id] = m.files + (attachments[id] ?? [])
    }

    /// ↑ on an empty field (the Claude CLI's key): every queued message back into the field, in order, to edit.
    public func editAllQueued(_ id: String) {
        guard let list = queued[id], !list.isEmpty else { return }
        queueHeld.remove(id)
        queued[id] = []
        let typed = drafts[id] ?? ""
        drafts[id] = Self.joined(list) + (typed.isEmpty ? "" : "\n\n" + typed)
        attachments[id] = list.flatMap(\.files) + (attachments[id] ?? [])
    }

    /// Hands one queued message to the tool now, while the turn runs (it reads it at its next step).
    public func sendQueuedNow(_ id: String, _ message: QueuedMessage.ID) {
        guard let m = queued[id]?.first(where: { $0.id == message }) else { return }
        removeQueued(id, message)
        Task { [weak self] in
            if await self?.say(id, m.text, files: m.files) == false {
                self?.queued[id, default: []].insert(m, at: 0)
                self?.queueHeld.insert(id)
            }

        }
    }

    /// The turn is over: what is queued goes out as one message, as many of them as fit in one (the rest follow when the next turn
    /// ends). If sending fails the queue is held, not retried on every event: the person sends it, edits it or types again.
    /// A session that idle-ended or was lost takes it too: the Core reopens it with the next message.
    func flushQueues() {
        for (id, list) in queued where !list.isEmpty && !queueHeld.contains(id) {
            guard let s = sessions.session(id), (s.live && s.idle) || s.idleEnded || s.state == .lost, canReply(s),
                !sending.contains(id), !waiting(id)
            else { continue }
            let batch = Self.batch(list)
            queued[id] = Array(list.dropFirst(batch.count))
            let text = Self.joined(batch)
            let files = batch.flatMap(\.files)
            Task { [weak self] in
                if await self?.say(id, text, files: files) == false {
                    self?.queued[id] = batch + (self?.queued[id] ?? [])
                    self?.queueHeld.insert(id)
                }
            }
        }
    }

    /// The first messages whose joined text stays under the Core's limit (always at least one).
    static func batch(_ list: [QueuedMessage]) -> [QueuedMessage] {
        var out: [QueuedMessage] = []
        for m in list {
            if !out.isEmpty, joined(out + [m]).utf8.count > messageLimit { break }
            out.append(m)
        }
        return out
    }

    /// Sends the held queue again (the person's choice).
    public func retryQueue(_ id: String) {
        queueHeld.remove(id)
        flushQueues()
    }

    static func joined(_ list: [QueuedMessage]) -> String {
        list.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
