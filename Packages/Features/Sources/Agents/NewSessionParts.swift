import CoreUI
import SwiftUI

/// One tool of the New AI Session sheet: a symbol, the name (never cut), and a sub-line. The chosen one is a filled well, with no
/// outline or ring; one that cannot start is dimmed and says why in its tooltip and its sub-line.
struct ToolTile: View {
    let name: String
    let line: String
    let symbol: String
    let selected: Bool
    /// Why it cannot be picked, or nil.
    var unavailable: String?
    let action: () -> Void
    @Environment(\.corePalette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.s1) {
                Image(systemName: symbol).coreFont(size: MacTextSize.title).frame(height: Space.s5)
                    .accessibilityHidden(true)
                Text(name).coreFont(size: MacTextSize.body, weight: .semibold).fixedSize(
                    horizontal: false, vertical: true)
                Text(unavailable ?? line).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(Space.s3).frame(maxWidth: .infinity, minHeight: Space.s8 * 2 + Space.s2, alignment: .topLeading)
            .background(selected ? GlassInk.wellHover : GlassInk.well, in: coreShape(Radius.row))
            .contentShape(coreShape(Radius.row))
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.row, scale: 0.98, hoverFill: true))
        .disabled(unavailable != nil)
        .help(unavailable ?? name + ": " + line)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One permission choice: its name and what it lets the AI do. The chosen one is a filled well with a check at the right.
struct PermissionRow: View {
    let title: String
    let line: String
    let selected: Bool
    var unavailable: String?
    let action: () -> Void
    @Environment(\.corePalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).coreFont(size: MacTextSize.body, weight: .semibold)
                    Text(unavailable ?? line).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Space.s2)
                Image(systemName: "checkmark").coreFont(size: MacTextSize.meta, weight: .semibold)
                    .opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .padding(.horizontal, Space.s3).padding(.vertical, Space.s2)
            .frame(maxWidth: .infinity, minHeight: Space.s8 + Space.s2, alignment: .leading)
            .background(selected ? GlassInk.wellHover : GlassInk.well, in: coreShape(Radius.row))
            .contentShape(coreShape(Radius.row))
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.row, scale: 0.99, hoverFill: true))
        .disabled(unavailable != nil)
        .help(unavailable ?? line)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The permission choices of a new AI session, in plain words.
enum NewPermission {
    static let all: [(id: String, title: String, line: String)] = [
        ("ask", "Asks First", "Asks before it edits files or runs commands."),
        ("accept_edits", "Accepts Edits", "Edits files on its own, asks before commands."),
        ("full_access", "Full Access", "Edits and runs anything on its runner without asking. Admin devices only."),
        ("sandboxed", "Sandboxed", "Does anything inside a sandbox with no network and no secrets."),
    ]
}
