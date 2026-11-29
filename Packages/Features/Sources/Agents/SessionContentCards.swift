import AppKit
import CoreUI
import SwiftUI

/// What a plan card can do in the open session (set by SessionView): go ahead with the plan, or start a change to it.
struct PlanActions {
    /// The newest plan's entry; older plan cards are history and show no buttons.
    var latest: Int64?
    var goAhead: () -> Void
    var change: () -> Void
}

extension EnvironmentValues {
    @Entry var planActions: PlanActions? = nil
    /// The session has ended or is lost: a tool step or helper still "running" in it never will, so it reads "stopped".
    @Entry var sessionOver = false
}

/// A plan the agent proposes (ExitPlanMode): titled, its Markdown in full (headings, steps, tables, code), and in a live
/// session Go ahead / Change it.
struct PlanCard: View {
    @Environment(\.coreAccent) private var paneAccent
    let text: String
    /// This card's entry seq; its buttons show only on the newest plan.
    var seq: Int64?
    @Environment(\.planActions) private var env
    private var actions: PlanActions? { env.flatMap { $0.latest == nil || $0.latest == seq ? $0 : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(spacing: Space.s3) {
                Image(systemName: "list.bullet.clipboard").coreFont(size: MacTextSize.body)
                    .foregroundStyle(SessionInk.text2).frame(width: Space.s4)
                Text("Plan").coreFont(size: MacTextSize.body, weight: .semibold)
                Spacer(minLength: 0)
            }
            MarkdownText(text).frame(maxWidth: .infinity, alignment: .leading)
            if let actions {
                HStack(spacing: Space.s2) {
                    Button("Go Ahead", action: actions.goAhead)
                        .buttonStyle(CoreButtonStyle(.prominent)).environment(\.coreKeycap, "⌘⏎")
                        .help("Approve the plan: the AI starts building it (⌘⏎)").keyHint(.goAhead)
                    Button("Change Plan…", action: actions.change)
                        .buttonStyle(CoreButtonStyle(.secondary, size: .medium)).environment(\.coreKeycap, "⇧⌘⏎")
                        .help("Write what to change in the plan (⇧⌘⏎)").keyHint(.changePlan)
                }
            }
        }
        .padding(Space.s3).frame(maxWidth: .infinity, alignment: .leading)
        .sessionSurface(radius: Radius.cardMac)
        .agentCopyMenu(text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Plan")
    }
}

/// What a person's message attached (`@path` at its end): images as thumbnails, other files as chips. Only files this Mac
/// can see are drawn as pictures; others show their name.
enum MessageFiles {
    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff"]

    /// The words and the attached paths of a message (paths are `@/...` tokens).
    static func split(_ text: String) -> (words: String, files: [String]) {
        var words: [Substring] = []
        var files: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let tokens = line.split(separator: " ")
            if !tokens.isEmpty, tokens.allSatisfy({ $0.hasPrefix("@/") }) {
                files += tokens.map { String($0.dropFirst()) }
            } else {
                words.append(line)
            }
        }
        return (words.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), files)
    }
}

struct MessageFilesView: View {
    let paths: [String]

    var body: some View {
        HStack(spacing: Space.s2) {
            ForEach(paths, id: \.self) { p in
                let url = URL(fileURLWithPath: p)
                if MessageFiles.imageTypes.contains(url.pathExtension.lowercased()),
                    FileManager.default.fileExists(atPath: p)
                {
                    FileImage(url: url, maxPixel: 512) { CoreChip(url.lastPathComponent, symbol: "doc", minWidth: 0) }
                        .frame(width: Space.s8 * 4, height: Space.s8 * 3)
                        .clipShape(coreShape(Radius.cardMac))
                        .help(p)
                        .accessibilityLabel("Image \(url.lastPathComponent)")
                } else {
                    CoreChip(url.lastPathComponent, symbol: "doc", minWidth: 0).help(p)
                }
            }
        }
    }
}
