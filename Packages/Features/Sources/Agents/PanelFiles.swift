import CoreUI
import SwiftUI

/// The Files tab: the session's project as a tree, one folder at a time (the Core lists a level per call), with the files this
/// session changed marked, and a preview of the picked file beside it. A Core without the listing route shows just the files
/// the session touched.
struct FilesTab: View {
    @Environment(\.coreAccent) private var paneAccent
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    @State private var open: Set<String> = []
    @State private var picked: String?
    @State private var query = ""
    /// Only the files this session changed (the "Changed" switch).
    @State private var changedOnly = false
    @FocusState private var filterFocus: Bool
    /// The tree's own height, so a short list does not leave an empty band above the preview.
    @State private var treeHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    /// One visible line of the tree.
    struct Line: Identifiable, Equatable {
        var path: String
        var entry: FolderEntry
        var depth: Int
        var id: String { path }
    }

    /// The tree flattened: a folder's children follow it while it is open.
    static func lines(_ folders: [String: FolderListing], open: Set<String>, dir: String = "", depth: Int = 0) -> [Line]
    {
        var out: [Line] = []
        for e in folders[dir]?.entries ?? [] {
            let path = dir.isEmpty ? e.name : dir + "/" + e.name
            out.append(Line(path: path, entry: e, depth: depth))
            if e.dir, open.contains(path) { out += lines(folders, open: open, dir: path, depth: depth + 1) }
        }
        return out
    }

    // v7 (2026-12-01): filter and All / Changed on top, the tree, the preview under it; the panel is too narrow for columns.
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(spacing: Space.s2) {
                HStack(spacing: Space.s2) {
                    Image(systemName: "magnifyingglass").foregroundStyle(SessionInk.text2).accessibilityHidden(true)
                    TextField("Filter Files", text: $query).textFieldStyle(.plain).focused($filterFocus)
                        .onKeyPress(.escape) {
                            query = ""
                            filterFocus = false
                            return .handled
                        }
                }
                .coreFont(size: MacTextSize.body).padding(.horizontal, Space.s2 + 2).frame(height: 30)
                .coreFieldSurface(focused: filterFocus)
                .help("Filter the files by name; Esc clears it")
                if model.sessionTools {
                    CoreSegmented(
                        "Files shown", segments: [CoreSegment(false, "All"), CoreSegment(true, "Changed")],
                        selection: $changedOnly, compact: true
                    )
                    .fixedSize()
                }
            }
            ScrollView {
                tree.padding(.bottom, Space.s2)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        treeHeight = $0
                    }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: picked == nil ? .infinity : min(max(treeHeight, 1), 240))
            if picked != nil {
                FilePreview(model: model, session: session, path: picked)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .onAppear { if picked == nil { picked = model.filesTouched(session.id).first?.path } }
        .task(id: session.id) { await model.listFolder(session.id) }
        .task(id: model.sessionTools) { await model.listFolder(session.id) }
    }

    private var tree: some View {
        let touched = model.filesTouched(session.id)
        let changed = touched.map(\.path)
        let created = Set(touched.filter(\.created).map(\.path))
        return VStack(alignment: .leading, spacing: Space.s1) {
            HStack {
                // The project's home (all its repos side by side), or the session's own folder without a project.
                Text(model.projectName(session) ?? "Session Folder").coreFont(size: MacTextSize.meta)
                    .foregroundStyle(SessionInk.text2).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if model.sessionTools {
                    CoreIconButton(symbol: "arrow.clockwise", label: "Reload the folder") {
                        Task {
                            for d in [""] + Array(open) { await model.listFolder(session.id, dir: d, force: true) }
                        }
                    }
                    .help("Reload the folder")
                }
            }
            let q = query.trimmingCharacters(in: .whitespaces)
            if model.sessionTools && !changedOnly {
                let all = Self.lines(model.folders[session.id] ?? [:], open: open)
                let lines =
                    q.isEmpty ? all : all.filter { $0.entry.dir || $0.entry.name.localizedCaseInsensitiveContains(q) }
                if model.folders[session.id]?[""] == nil {
                    Text("Loading the folder…").coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                } else if let why = model.folders[session.id]?[""]?.failure {
                    // A folder that could not be read is not an empty one (U-15).
                    CoreNotice(
                        symbol: "exclamationmark.triangle", title: "The folder could not be listed.", text: why,
                        tone: .warn)
                    Button("Try Again") { Task { await model.listFolder(session.id, force: true) } }
                        .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                } else if lines.isEmpty {
                    Text("This folder is empty.").coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                }
                ForEach(lines) { l in
                    row(
                        l,
                        tag: l.entry.dir
                            ? nil
                            : created.contains { $0 == l.path || $0.hasSuffix("/" + l.path) }
                                ? "New"
                                : changed.contains { $0 == l.path || $0.hasSuffix("/" + l.path) } ? "Changed" : nil)
                }
                if model.folders[session.id]?[""]?.truncated == true {
                    Text("Only the first 500 entries of a folder are listed.").coreFont(size: MacTextSize.meta)
                        .foregroundStyle(SessionInk.text2)
                }
            } else {
                let shown = q.isEmpty ? touched : touched.filter { $0.path.localizedCaseInsensitiveContains(q) }
                if shown.isEmpty {
                    Text(touched.isEmpty ? "Nothing changed yet." : "No changed file matches.").coreFont(
                        size: MacTextSize.meta
                    )
                    .foregroundStyle(SessionInk.text2)
                }
                ForEach(shown) { f in
                    Button {
                        picked = f.path
                    } label: {
                        HStack(spacing: Space.s2) {
                            Image(systemName: f.created ? "doc.badge.plus" : "pencil").foregroundStyle(SessionInk.text2)
                                .frame(width: Space.s4)
                            Text(f.name).coreFont(size: MacTextSize.body, design: .monospaced).lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Space.s2).frame(minHeight: 28).contentShape(Rectangle())
                        .background(picked == f.path ? SessionInk.selected : .clear, in: coreShape(Radius.control))
                    }
                    .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
                    .help(f.path)
                }
            }
        }
    }

    private func row(_ l: Line, tag: String?) -> some View {
        Button {
            if l.entry.dir {
                withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) {
                    if open.contains(l.path) { open.remove(l.path) } else { open.insert(l.path) }
                }
                if open.contains(l.path) { Task { await model.listFolder(session.id, dir: l.path) } }
            } else {
                picked = l.path
            }
        } label: {
            HStack(spacing: Space.s2) {
                Image(systemName: "chevron.right").coreFont(size: MacTextSize.meta, weight: .semibold)
                    .foregroundStyle(SessionInk.text2).rotationEffect(.degrees(open.contains(l.path) ? 90 : 0))
                    .opacity(l.entry.dir ? 1 : 0).frame(width: Space.s3)
                Image(systemName: l.entry.dir ? "folder" : FilePreview.isImage(l.path) ? "photo" : "doc")
                    .foregroundStyle(SessionInk.text2).frame(width: Space.s4)
                Text(l.entry.name).coreFont(size: MacTextSize.body, design: l.entry.dir ? .default : .monospaced)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Space.s1)
                if let tag {
                    Text(tag).coreFont(size: MacTextSize.floor).foregroundStyle(GlassInk.amberInk)
                        .fixedSize().help(tag + " in this session")
                }
            }
            .padding(.leading, CGFloat(l.depth) * Space.s3 + Space.s1).padding(.trailing, Space.s1)
            .frame(minHeight: 28).contentShape(Rectangle())
            .background(picked == l.path ? SessionInk.selected : .clear, in: coreShape(Radius.control))
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        .help(l.path)
    }
}

/// The picked file: a picture, its text, or (when the Core cannot send the file) its edits from this session. The text and
/// the picture come from disk when the session runs on this Mac; on another runner they wait for the Core's file route.
struct FilePreview: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let path: String?
    @State private var text: String?
    @Environment(\.corePalette) private var palette

    static func isImage(_ path: String) -> Bool {
        ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp"].contains(
            (path as NSString).pathExtension.lowercased())
    }

    /// The file on this Mac, when the session's runner is this Mac and it reported its folder.
    private var local: URL? {
        guard let path, let folder = session.folder, !folder.isEmpty,
            model.host?.thisMacRunnerID == session.runner
        else { return nil }
        return URL(fileURLWithPath: folder).appendingPathComponent(path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if let path {
                Text(path).coreFont(size: MacTextSize.meta, design: .monospaced).foregroundStyle(palette.text2)
                    .lineLimit(1).truncationMode(.middle).help(path)
                ScrollView([.vertical, .horizontal]) { content(path).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollIndicators(.never)
            } else {
                Text("Pick a file to preview it.").coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
            }
        }
        .padding(Space.s3).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SessionInk.card, in: coreShape(Radius.cardMac))
        .task(id: path) {
            text = nil
            guard let url = local, let path, !Self.isImage(path) else { return }
            text = await Self.read(url)
        }
    }

    @ViewBuilder private func content(_ path: String) -> some View {
        if Self.isImage(path) {
            if let url = local {
                FileImage(url: url, maxPixel: 1024, fill: false) { reason("This picture could not be read.") }
            } else {
                reason("Needs the Core's file route to show a picture from another runner (coming).")
            }
        } else if let text {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(text.components(separatedBy: "\n").prefix(400).enumerated()), id: \.offset) { i, l in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                        Text("\(i + 1)").frame(width: Space.s6, alignment: .trailing).foregroundStyle(palette.text2)
                        Text(l.isEmpty ? " " : l).lineLimit(1).fixedSize()
                    }
                    .coreFont(size: 12, design: .monospaced)
                }
            }
            .textSelection(.enabled)
        } else {
            let edits = PanelRules.diff(model.transcripts[session.id]?.entries[...] ?? [], path: path)
            if edits.isEmpty {
                reason(
                    local == nil
                        ? "Needs the Core's file route to show a file from another runner (coming)." : "Loading…")
            } else {
                DiffBlock(lines: edits)
            }
        }
    }

    private func reason(_ words: String) -> some View {
        Text(words).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
    }

    /// The first 100 KB as text; nil when it is not text.
    @concurrent private static func read(_ url: URL) async -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let data = try? h.read(upToCount: 100_000) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
