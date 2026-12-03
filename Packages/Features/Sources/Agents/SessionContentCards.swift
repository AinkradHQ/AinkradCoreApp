import AppKit
import CoreUI
import SwiftUI

/// What a plan card can do in the open session (set by SessionView): go ahead with the plan, or start a change to it.
struct PlanActions {
    /// The newest plan's entry; older plan cards are history and show no buttons.
    var latest: Int64?
    var goAhead: () -> Void
    var change: () -> Void
    /// Sends words about the plan as your message: a step changed, removed or added.
    var say: (String) -> Void = { _ in }
    /// Starts a question about the plan in the message field.
    var ask: () -> Void = {}
    /// When Start was pressed on the newest plan: the card shows it in place of its buttons.
    var startedAt: Date?
    /// The AI is working now. When it is not, the running step shows no working bar: the AI stopped (to ask, or it ended)
    /// before it marked the step (2026-12-03: a bar that kept moving after "Your turn" looked stuck).
    var working = true
    /// Opens the side panel's Overview, where a started plan's steps tick off (Ahmed, 2026-12-03: the conversation keeps
    /// scrolling, so the steps live beside it).
    var showSteps: () -> Void = {}

    /// What Start sends when the AI has no plan request open. The card shows it, so the column draws no bubble for it.
    static let startWords = "The plan is approved. Go ahead and build it."
}

extension EnvironmentValues {
    @Entry var planActions: PlanActions? = nil
    /// The AI's latest task list in the open session: the newest plan's steps tick off from it.
    @Entry var planTodos: [TodoItem] = []
    /// The session has ended or is lost: a tool step or helper still "running" in it never will, so it reads "stopped".
    @Entry var sessionOver = false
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
