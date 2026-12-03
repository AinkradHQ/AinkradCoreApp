import Foundation

/// A plan the AI proposes, as steps: from a ```plan block of JSON in its answer (the Core asks for one, 2026-12-02), or from
/// the numbered list of a Markdown plan (ExitPlanMode). Pure, so it is tested.
struct PlanDraft: Equatable {
    struct Step: Equatable {
        var title: String
        var detail: String
        /// Repos, folders and files the step touches, as written.
        var files: [String]
    }
    var title: String?
    var steps: [Step]

    /// The answer split around its ```plan block: the words before it, the plan, the words after.
    static func fenced(_ text: String) -> (before: String, plan: PlanDraft, after: String)? {
        guard let open = text.range(of: "```plan\n") ?? text.range(of: "```plan\r\n"),
            let close = text.range(of: "\n```", range: open.upperBound..<text.endIndex),
            let plan = json(String(text[open.upperBound..<close.lowerBound]))
        else { return nil }
        let before = String(text[..<open.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let after = String(text[close.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (before, plan, after)
    }

    /// `{"title": "…", "steps": [{"title": "…", "detail": "…", "files": ["…"]}]}`; nil unless it has a step.
    static func json(_ s: String) -> PlanDraft? {
        guard let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
            let list = o["steps"] as? [[String: Any]]
        else { return nil }
        let steps = list.compactMap { s -> Step? in
            guard let t = (s["title"] as? String)?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            return Step(
                title: t, detail: s["detail"] as? String ?? "",
                files: (s["files"] as? [String] ?? []).filter { !$0.isEmpty })
        }
        return steps.isEmpty ? nil : PlanDraft(title: o["title"] as? String, steps: steps)
    }

    /// The top-level numbered list of a Markdown plan, nil with fewer than two items. A bold lead (`**Core:** …`) or the
    /// first sentence is the title; the rest, and the lines indented under it, the detail; `code` that looks like a path is
    /// a file.
    static func markdown(_ text: String) -> PlanDraft? {
        var title: String?
        var items: [(head: String, more: [String])] = []
        for raw in text.components(separatedBy: "\n") {
            let indent = raw.prefix(while: { $0 == " " }).count
            let line = raw.trimmingCharacters(in: .whitespaces)
            if indent <= 3, let head = numbered(line) {
                items.append((head, []))
            } else if !items.isEmpty, indent > 0, !line.isEmpty {
                items[items.count - 1].more.append(line)
            } else if items.isEmpty, title == nil, line.hasPrefix("#") {
                title = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            }
        }
        guard items.count >= 2 else { return nil }
        let steps = items.map { item -> Step in
            let (t, d) = split(item.head)
            let detail = ([d] + item.more).filter { !$0.isEmpty }.joined(separator: " ")
            return Step(title: t, detail: detail, files: paths(item.head + " " + item.more.joined(separator: " ")))
        }
        return PlanDraft(title: title, steps: steps)
    }

    private static func numbered(_ line: String) -> String? {
        let digits = line.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count <= 2 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " else { return nil }
        return rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
    }

    /// "**Core:** when no converter…" → ("Core", "when no converter…"); else the first sentence, when short enough.
    static func split(_ head: String) -> (String, String) {
        if head.hasPrefix("**"), let end = head.range(of: "**", range: head.index(head.startIndex, offsetBy: 2)..<head.endIndex) {
            var t = String(head[head.index(head.startIndex, offsetBy: 2)..<end.lowerBound]).trimmingCharacters(in: .whitespaces)
            var rest = String(head[end.upperBound...]).trimmingCharacters(in: .whitespaces)
            if t.hasSuffix(":") { t.removeLast() }
            if rest.hasPrefix(":") { rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces) }
            return (t, rest)
        }
        for sep in [": ", ". ", " — ", " - "] {
            if let r = head.range(of: sep), head.distance(from: head.startIndex, to: r.lowerBound) <= 70 {
                let t = String(head[..<r.lowerBound])
                let rest = String(head[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                return (t, rest)
            }
        }
        return (head, "")
    }

    /// The `code` spans that look like a path or a file name.
    static func paths(_ s: String) -> [String] {
        let parts = s.components(separatedBy: "`")
        var out: [String] = []
        for (i, p) in parts.enumerated() where i % 2 == 1 {
            let looks = p.contains("/") || p.range(of: #"^[\w.-]+\.[a-z]{1,5}$"#, options: .regularExpression) != nil
            if looks, !p.contains(" "), !out.contains(p) { out.append(p) }
        }
        return out
    }

    /// Each step's state from the AI's task list: by position when the lists are the same length, else by the step's title.
    func progress(_ todos: [TodoItem]) -> [TodoItem.Status?] {
        guard !todos.isEmpty else { return steps.map { _ in nil } }
        if todos.count == steps.count { return todos.map(\.status) }
        return steps.map { s in
            let key = s.title.lowercased().prefix(24)
            return todos.first { t in
                let tt = t.text.lowercased()
                return tt.contains(key) || s.title.lowercased().contains(tt.prefix(24))
            }?.status
        }
    }
}
