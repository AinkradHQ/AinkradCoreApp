import AppKit
import CoreUI
import SwiftUI

/// The harness as a rounded tile: blue, with its symbol. (A tile, not a circle: rounded rectangles only.)
struct AgentMark: View {
    @Environment(\.coreAccent) private var paneAccent
    let harness: String
    var size: CGFloat = MacSize.controlLg
    @Environment(\.corePalette) private var palette
    var body: some View {
        IconTile(AgentsModel.harnessSymbol(harness), hue: GlassInk.accent(paneAccent), size: size)
            .accessibilityHidden(true)
    }
}

/// An outcome in place: a symbol, the words, and the reason. Never colour alone.
struct NoticeBanner: View {
    let notice: InlineNotice
    var body: some View {
        CoreNotice(symbol: notice.symbol, title: notice.title, text: notice.detail, tone: notice.tone)
    }
}

extension View {
    /// The head of a pane section: a label that screen readers announce as a heading.
    func agentHeading() -> some View { accessibilityAddTraits(.isHeader) }
}

extension View {
    /// Copy in the context menu. (Not `.textSelection`: with it on many rows, VoiceOver and the accessibility tree recurse until the
    /// app overflows its stack, seen on macOS 27 with two session panes open.)
    func agentCopyMenu(_ text: String) -> some View {
        contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }
}

/// Which single letters are shortcuts in the Agents panes (A archive, C cancel, E end, K kill, P pin, R resume, W wake). While a text field
/// has focus, typing never is one. Pure, so a test can hold the rule.
enum PaneKeys {
    static let letters: Set<String> = ["a", "c", "e", "k", "p", "r", "w"]
    static func shortcut(_ typed: String, typing: Bool) -> String? {
        let k = typed.lowercased()
        return !typing && letters.contains(k) ? k : nil
    }
}
