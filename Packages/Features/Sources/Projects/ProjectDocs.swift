// ProjectDocs — the Docs page of a project's space (plan R6-06): the project's Lore notes grouped by tag (plans, specs,
// runbooks, other), a search inside the project, "Import From Repo…" (R4-02's `LoreImport.fromRepo`), New Doc, and a click
// opens the note in the Lore space. Note text is outside data: it is read only to find its `#tags`, and titles and snippets
// are shown as plain text, never as links.
import CoreKit
import CoreUI
import LoreImport
import Observation
import SwiftUI

/// The four groups of the page.
enum DocGroup: Int, CaseIterable, Identifiable {
    case plans, specs, runbooks, chapters, research, other
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .plans: "Plans"
        case .specs: "Specs"
        case .runbooks: "Runbooks"
        case .chapters: "Chapters"
        case .research: "Research"
        case .other: "Other"
        }
    }
    var symbol: String {
        switch self {
        case .plans: "list.bullet.rectangle"
        case .specs: "doc.text"
        case .runbooks: "checklist"
        case .chapters: "book"
        case .research: "magnifyingglass"
        case .other: "doc"
        }
    }

    /// The first of `#plan(s)`, `#spec(s)`, `#runbook(s)` in the text (any case), else Other.
    /// ponytail: a `#tag` inside a code block counts too; the Core's own tag list would be exact once the list route carries tags.
    /// A book project (kind Docs) groups by what the title says: Chapters, Research, Other.
    static func ofBook(title: String) -> DocGroup {
        let t = title.lowercased()
        return t.hasPrefix("chapter") ? .chapters : t.hasPrefix("research") ? .research : .other
    }

    /// The first words of a note that are not a heading or a tag line, for a tile.
    static func excerpt(_ text: String) -> String {
        let line = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { l in
            !l.isEmpty && !l.hasPrefix("#") && !l.hasPrefix("```")
        }
        return String(line.joined(separator: " ").prefix(160))
    }

    static func of(text: String) -> DocGroup {
        var found = Set<DocGroup>()
        for word in text.split(whereSeparator: { $0.isWhitespace }) where word.first == "#" {
            let tag = word.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.lowercased()
            switch tag {
            case "plan", "plans": found.insert(.plans)
            case "spec", "specs": found.insert(.specs)
            case "runbook", "runbooks": found.insert(.runbooks)
            default: break
            }
        }
        return [DocGroup.plans, .specs, .runbooks].first(where: found.contains) ?? .other
    }
}

struct DocItem: Identifiable, Equatable {
    var id: String
    var title: String
    var group: DocGroup
    var excerpt = ""
}

@MainActor @Observable
final class ProjectDocs {
    enum Phase: Equatable {
        case loading, ready
        case failed(String)
    }

    /// How many notes are read for their tags; the rest of a larger project list as Other.
    static let tagReadLimit = 100

    @ObservationIgnored unowned let model: ProjectsModel
    let project: ProjectItem
    var phase = Phase.loading
    var docs: [DocItem] = []
    var query = "" {
        didSet {
            if query != oldValue {
                notice = nil
                scheduleSearch()
            }
        }
    }
    /// nil = not searching; the hits of the typed words otherwise.
    var hits: [DocItem]?
    var notice: String?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    init(model: ProjectsModel, project: ProjectItem) {
        self.model = model
        self.project = project
    }

    private var pid: String { String(project.id) }
    var canImport: Bool { LoreImport.supports(model.lore) && !model.readOnly }

    func grouped() -> [(DocGroup, [DocItem])] {
        DocGroup.allCases.compactMap { g in
            let rows = docs.filter { $0.group == g }
            return rows.isEmpty ? nil : (g, rows)
        }
    }

    func load() async {
        guard let service = model.lore else {
            phase = .failed("Not connected to the Core.")
            return
        }
        do {
            let notes = try await service.list(filter: LoreFilter(kind: "note", project: pid))
            phase = .ready
            notice = nil
            docs = notes.map { DocItem(id: $0.id, title: Self.title($0), group: .other) }
            let read = Array(notes.prefix(Self.tagReadLimit))
            // Eight reads at a time: a project with many notes does not open a hundred requests at once.
            var groups: [String: DocGroup] = [:]
            var excerpts: [String: String] = [:]
            let book = project.allKinds == [.other]
            for chunk in stride(from: 0, to: read.count, by: 8).map({ Array(read[$0..<min($0 + 8, read.count)]) }) {
                await withTaskGroup(of: (String, DocGroup, String)?.self) { all in
                    for n in chunk {
                        all.addTask {
                            (try? await service.note(n.id)).map {
                                (n.id, book ? DocGroup.ofBook(title: n.title) : DocGroup.of(text: $0.text), DocGroup.excerpt($0.text))
                            }
                        }
                    }
                    for await r in all { if let r { (groups[r.0], excerpts[r.0]) = (r.1, r.2) } }
                }
            }
            for i in docs.indices {
                docs[i].group = groups[docs[i].id] ?? (book ? DocGroup.ofBook(title: docs[i].title) : .other)
                docs[i].excerpt = excerpts[docs[i].id] ?? ""
            }
        } catch {
            phase = .failed("Unable to load the docs. Check the connection to the Core and try again.")
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else {
            hits = nil
            return
        }
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, let service = model.lore else { return }
            do {
                let r = try await service.search(
                    words, filter: LoreFilter(kind: "note", project: pid), limit: 40)
                guard !Task.isCancelled else { return }
                hits = r.hits.map { DocItem(id: $0.note.id, title: Self.title($0.note), group: .other) }
            } catch {
                guard !Task.isCancelled else { return }
                hits = []
                notice = "Unable to search the docs."
            }
        }
    }

    func open(_ id: String) { model.openNote?(id) }

    /// A blank note in this project, opened in Lore at once.
    func newDoc() {
        Task {
            if let why = await model.createDoc(in: project) { notice = why } else {
                notice = nil
                await load()
            }
        }
    }

    func importFromRepo() {
        let names = Dictionary(
            model.projects.map { (String($0.id), $0.name) }, uniquingKeysWith: { a, _ in a })
        LoreImport.fromRepo(host: model.host, service: model.lore, projects: names, project: pid)
    }

    static func title(_ n: LoreNote) -> String { n.title.isEmpty ? "Untitled" : n.title }
}
