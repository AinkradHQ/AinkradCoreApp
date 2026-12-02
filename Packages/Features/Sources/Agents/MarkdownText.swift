import AppKit
import CoreUI
import SwiftUI

/// One block of an agent's answer. A small parser, not a full Markdown engine: paragraphs, headings (shown as bold lines),
/// bullet and numbered items, and fenced code. Inline styles (bold, italics, `code`, links) are `AttributedString`'s.
enum MarkdownBlock: Equatable {
    case paragraph(String)
    case heading(String)
    case item(marker: String, text: String)
    case code(language: String, text: String)
    case table(header: [String], rows: [[String]])
    case quote(String)
    case rule
    /// `![alt](src)` on a line of its own: a local file this Mac can read, or an https address.
    case image(alt: String, src: String)

    static func cells(_ line: String) -> [String] { GFMTable.cells(line) }

    /// `![alt](src)` alone on a line.
    static func image(_ line: String) -> MarkdownBlock? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("!["), t.hasSuffix(")"), let mid = t.range(of: "](") else { return nil }
        let alt = String(t[t.index(t.startIndex, offsetBy: 2)..<mid.lowerBound])
        let src = String(t[mid.upperBound..<t.index(before: t.endIndex)])
        return src.isEmpty ? nil : .image(alt: alt, src: src)
    }

    static func isSeparator(_ line: String) -> Bool { GFMTable.isSeparator(line) }

    /// Parsed answers, kept so a redraw (every scroll frame re-runs the rows' bodies) never parses the same text twice.
    /// ponytail: a plain dictionary cleared when it passes 400 entries; an LRU if answers churn more than that.
    private static let parsed = TextCache<[MarkdownBlock]>(limit: 400)
    private static let inlined = TextCache<AttributedString>(limit: 2000)

    static func parse(_ source: String) -> [MarkdownBlock] { parsed.value(source, parseFresh) }

    private static func parseFresh(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var fence: (language: String, lines: [String])?
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        let rawLines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var skip = 0
        for (n, raw) in rawLines.enumerated() {
            if skip > 0 {
                skip -= 1
                continue
            }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if var f = fence {
                if line.hasPrefix("```") {
                    blocks.append(.code(language: f.language, text: f.lines.joined(separator: "\n")))
                    fence = nil
                } else {
                    f.lines.append(raw)
                    fence = f
                }
            } else if line.hasPrefix("```") {
                flush()
                fence = (String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), [])
            } else if let count = GFMTable.extent(rawLines, at: n) {
                flush()
                blocks.append(
                    .table(header: cells(line), rows: rawLines[(n + 2)..<(n + count)].map { cells($0) }))
                skip = count - 1
            } else if line.hasPrefix(">") {
                flush()
                blocks.append(.quote(String(line.drop(while: { $0 == ">" })).trimmingCharacters(in: .whitespaces)))
            } else if line == "---" || line == "***" {
                flush()
                blocks.append(.rule)
            } else if line.isEmpty {
                flush()
            } else if let img = image(line) {
                flush()
                blocks.append(img)
            } else if line.hasPrefix("#"), let h = line.drop(while: { $0 == "#" }).first, h == " " {
                flush()
                blocks.append(.heading(String(line.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)))
            } else if let item = listItem(line) {
                flush()
                blocks.append(item)
            } else {
                paragraph.append(line)
            }
        }
        // An unclosed fence (the answer is still streaming) shows what it has as code.
        if let f = fence { blocks.append(.code(language: f.language, text: f.lines.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    private static func listItem(_ line: String) -> MarkdownBlock? {
        for bullet in ["- ", "* ", "+ "] where line.hasPrefix(bullet) {
            return .item(marker: "•", text: String(line.dropFirst(2)))
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count < 4, line.dropFirst(digits.count).hasPrefix(". ") {
            return .item(marker: "\(digits).", text: String(line.dropFirst(digits.count + 2)))
        }
        return nil
    }

    /// Inline styles as an `AttributedString`. Only http(s) links stay links; nothing is ever run as HTML.
    static func inline(_ text: String) -> AttributedString { inlined.value(text, inlineFresh) }

    private static func inlineFresh(_ text: String) -> AttributedString {
        var out =
            (try? AttributedString(
                markdown: text,
                options: .init(
                    interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
            )) ?? AttributedString(text)
        for run in out.runs {
            if let url = run.link, !["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                out[run.range].link = nil
            } else if run.link != nil {
                out[run.range].foregroundColor = GlassInk.blueInk  // links in the accent
            }
            if run.inlinePresentationIntent?.contains(.code) == true {
                out[run.range].font = .system(size: MacTextSize.body, design: .monospaced)
                out[run.range].backgroundColor = ThreadInk.well
            }
        }
        return out
    }
}

/// The agent's answer, formatted.
struct MarkdownText: View {
    let source: String
    private let blocks: [MarkdownBlock]
    /// True while this answer is still being written: a soft caret ends its last paragraph (static under Reduce Motion).
    var streaming = false

    init(_ source: String, streaming: Bool = false) {
        self.source = source
        self.streaming = streaming
        blocks = MarkdownBlock.parse(NextLine.strip(source))
    }

    /// The words of a paragraph, for finding the file a code block after it is about.
    private static func words(_ b: MarkdownBlock) -> String? {
        if case .paragraph(let t) = b { return t }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                switch block {
                case .paragraph(let t):
                    if streaming && index == blocks.count - 1 {
                        CaretParagraph(text: MarkdownBlock.inline(t))
                    } else {
                        Text(MarkdownBlock.inline(t)).lineSpacing(6).textSelection(.enabled)
                    }
                case .heading(let t):
                    // A heading is 17 pt semibold, a step above the 15 pt prose, with room above it.
                    Text(MarkdownBlock.inline(t)).coreFont(size: ThreadText.prose + 2, weight: .semibold)
                        .padding(.top, Space.s2).textSelection(.enabled)
                case .item(let marker, let t):
                    HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                        // One 20 pt marker column for bullets and numbers alike, numbers right-aligned in it. A bullet is a
                        // small rounded square (the mockup's), not a dot character.
                        Group {
                            if marker == "•" {
                                coreShape(Space.s1 / 2).fill(ThreadInk.ink2).frame(width: 5, height: 5).offset(y: -1)
                            } else {
                                Text(marker).foregroundStyle(ThreadInk.ink2).monospacedDigit()
                            }
                        }
                        .frame(width: 20, alignment: .trailing)
                        Text(MarkdownBlock.inline(t)).lineSpacing(6).textSelection(.enabled)
                    }
                case .code(let lang, let t):
                    CodeBlock(text: t, language: lang, before: index > 0 ? Self.words(blocks[index - 1]) : nil)
                case .table(let header, let rows):
                    MarkdownTable(header: header, rows: rows)
                case .quote(let t):
                    // A quote has a tone bar at its left: a step of tone, not an outline.
                    Text(MarkdownBlock.inline(t)).foregroundStyle(ThreadInk.ink2).textSelection(.enabled)
                        .padding(.leading, 14).padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .leading) { Rectangle().fill(ThreadInk.well2).frame(width: 3) }
                case .rule:
                    // A rule is space, not a line.
                    Color.clear.frame(height: Space.s4)
                case .image(let alt, let src):
                    MarkdownImage(alt: alt, src: src)
                }
            }
        }
        // Conversation prose: 15 pt, unboxed, regular weight.
        .coreFont(size: ThreadText.prose).foregroundStyle(ThreadInk.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A code block as a card (the mockup's): a header with the language, Wrap, Copy and Apply. Apply writes the block to the file
/// named in the fence or the sentence before it; a block that names none asks which of the session's files.
private struct CodeBlock: View {
    let text: String
    /// The fence's whole info string (```swift Sources/A.swift).
    var language = ""
    var before: String?
    @Environment(\.applyCode) private var apply
    @State private var copied = false
    @State private var wrap = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s1) {
                let target = CodeTarget.path(info: language, before: before)
                Text(
                    ([language.split(separator: " ").first.map { String($0).components(separatedBy: ":")[0] } ?? "code", target]
                        .compactMap { $0 }).joined(separator: " · ")
                )
                .coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink3).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Space.s2)
                Button(wrap ? "No Wrap" : "Wrap") { wrap.toggle() }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .help(wrap ? "Scroll long lines" : "Wrap long lines")
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(CoreButtonStyle(.plain, size: .small)).help("Copy the code")
                if let apply {
                    if let target {
                        Button("Apply to File") { apply.write(target, text) }
                            .buttonStyle(CoreButtonStyle(.secondary, size: .small)).help("Write this to \(target)")
                    } else if !apply.files.isEmpty {
                        CoreDropdown(items: apply.files.map { f in CoreDropdownItem(f) { apply.write(f, text) } }) {
                            Text("Apply to File").coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink)
                                .padding(.horizontal, 10).frame(height: MacSize.controlSm + 4)
                                .background(ThreadInk.well2, in: coreShape(Radius.control))
                        }
                        .help("Apply to a file: pick which").accessibilityLabel("Apply to a file")
                    }
                }
            }
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6)
            let code = Text(SyntaxHighlight.attributed(text))
                .font(.system(size: 12.5, design: .monospaced)).lineSpacing(3).textSelection(.enabled)
            if wrap {
                code.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 12)
            } else {
                ScrollView(.horizontal) { code.fixedSize().padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 12) }
                    .scrollIndicators(.never)
            }
        }
        .background(ThreadInk.code, in: coreShape(12))
    }
}

/// A Markdown table (v6): raised on the pane, the header one tone step up, rows told apart by tone, no grid lines. Scrolls
/// sideways when it does not fit.
private struct MarkdownTable: View {
    let header: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal) {
            // One grid, so the columns line up; each cell carries its row's tone, so the bands are unbroken.
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { cells(header, head: true, tone: ThreadInk.well) }
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    GridRow { cells(r, head: false, tone: i % 2 == 1 ? ThreadInk.well.opacity(0.45) : .clear) }
                }
            }
            .textSelection(.enabled)
        }
        .scrollIndicators(.never)
        .background(ThreadInk.raise, in: coreShape(12)).clipShape(coreShape(12))
    }

    @ViewBuilder private func cells(_ row: [String], head: Bool, tone: Color) -> some View {
        ForEach(Array(row.enumerated()), id: \.offset) { _, c in
            Text(MarkdownBlock.inline(c)).fontWeight(head ? .semibold : .regular)
                .foregroundStyle(head ? ThreadInk.ink2 : ThreadInk.ink)
                .coreFont(size: ThreadText.ui + 0.5)
                .padding(.horizontal, 12).padding(.vertical, head ? 9 : 8)
                .frame(minWidth: 90, maxWidth: .infinity, alignment: .leading)
                // Square bands: only the table itself is rounded (Ahmed, 2026-12-01).
                .background(Rectangle().fill(tone))
        }
    }
}

/// An image in an answer: a local file this Mac can read, or an https address (plain http is not fetched). It keeps its
/// shape up to the reading width; what cannot load shows its words and address instead.
private struct MarkdownImage: View {
    let alt: String
    let src: String

    var body: some View {
        Group {
            if let url = URL(string: src), url.scheme == "https" {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        picture(image)
                    } else if phase.error != nil {
                        fallback
                    } else {
                        CoreSkeleton(coreShape(Radius.cardMac)).frame(width: Space.s8 * 8, height: Space.s8 * 5)
                    }
                }
            } else if FileManager.default.fileExists(
                atPath: src.hasPrefix("file://") ? String(src.dropFirst(7)) : src)
            {
                FileImage(
                    url: URL(fileURLWithPath: src.hasPrefix("file://") ? String(src.dropFirst(7)) : src),
                    maxPixel: 1600, fill: false
                ) { fallback }
                .frame(maxWidth: Space.s8 * 18, maxHeight: Space.s8 * 12, alignment: .leading)
                .clipShape(coreShape(Radius.cardMac)).help(alt.isEmpty ? src : alt)
            } else {
                fallback
            }
        }
        .accessibilityLabel(alt.isEmpty ? "Image" : alt)
    }

    private func picture(_ image: Image) -> some View {
        image.resizable().scaledToFit().frame(maxWidth: Space.s8 * 18, maxHeight: Space.s8 * 12, alignment: .leading)
            .clipShape(coreShape(Radius.cardMac)).help(alt.isEmpty ? src : alt)
    }

    private var fallback: some View {
        CoreChip(alt.isEmpty ? src : alt, symbol: "photo", minWidth: 0).help(src)
    }
}

/// The last paragraph of an answer that is still being written: its text and a calm caret that breathes between faint and full
/// about every 0.6 s. Reduce Motion keeps the breath (opacity only).
private struct CaretParagraph: View {
    @Environment(\.coreAccent) private var paneAccent
    let text: AttributedString
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        // Reduce Motion keeps the same 0.6 s breath: it is opacity only, never movement.
        TimelineView(.periodic(from: .now, by: 0.6)) { ctx in
            paragraph(on: Int(ctx.date.timeIntervalSinceReferenceDate / 0.6) % 2 == 0)
                .animation(Motion.out(0.3), value: Int(ctx.date.timeIntervalSinceReferenceDate / 0.6) % 2)
        }
    }

    private func paragraph(on: Bool) -> some View {
        var caret = AttributedString(" \u{258D}")
        caret.foregroundColor = GlassInk.accent(paneAccent).opacity(on ? 1 : 0.25)
        return Text(text + caret).lineSpacing(6).textSelection(.enabled)
    }
}

/// A text → result cache shared by every row (thread-safe; tests call the parsers from many threads). Cleared, not evicted
/// one by one, when it passes its limit.
final class TextCache<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var store: [String: Value] = [:]
    private let limit: Int
    init(limit: Int) { self.limit = limit }

    func value(_ key: String, _ make: (String) -> Value) -> Value {
        lock.lock()
        if let hit = store[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        let out = make(key)
        lock.lock()
        if store.count > limit { store.removeAll(keepingCapacity: true) }
        store[key] = out
        lock.unlock()
        return out
    }
}
