import CoreUI
import SwiftUI

/// One AI session in the sidebar: its task title on one line, under it a state square, the state word and the age.
struct SidebarRow: View {
    let model: AgentsModel
    let session: AgentSessionInfo
    let selected: Bool
    let cursor: Bool
    let waiting: Bool
    /// The project's name, shown after the state where the row is out of its project group (Needs You, a filter).
    let project: String?
    let now: Date
    let open: () -> Void
    @Environment(\.corePalette) private var palette

    var body: some View {
        let s = session
        let st = SidebarGroups.stateWord(s, waiting: waiting)
        let title = model.title(s)
        let meta = [st.word, project, SidebarGroups.shortAge(s.updatedAt, now: now)].compactMap { $0 }
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).coreFont(size: MacTextSize.body, weight: selected ? .semibold : .medium)
                    .lineLimit(1).truncationMode(.tail)
                HStack(spacing: Space.s2 - 2) {
                    StateSquare(kind: st.kind)
                    Text(meta.joined(separator: " · ")).coreFont(size: MacTextSize.meta)
                        .foregroundStyle(st.kind == .needs ? GlassInk.amberInk : palette.text2).lineLimit(1)
                }
            }
            .padding(.leading, project == nil ? Space.s8 - 2 : Space.s3).padding(.trailing, Space.s2)
            .padding(.vertical, Space.s1 + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? palette.navActive : cursor ? palette.uDim : .clear, in: coreShape(Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        // No prompt title yet: the first message becomes it, never an id.
        .onAppear { model.loadTitle(s.id) }
        .help("\(title)\n\(st.word)")
        .accessibilityLabel("\(title), \(st.word)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A full-width sidebar button: icon, name, then a trailing view (a count or a key).
struct SidebarPlace<Trailing: View>: View {
    let symbol: String
    let name: String
    let help: String
    var disabledWhy: String?
    /// The page being shown: the quiet nav fill.
    var on = false
    let action: () -> Void
    @ViewBuilder let trailing: Trailing
    @Environment(\.corePalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s2) {
                Image(systemName: symbol).frame(width: Space.s4).foregroundStyle(palette.text2)
                    .accessibilityHidden(true)
                Text(name)
                Spacer(minLength: Space.s2)
                trailing
            }
            .coreFont(size: MacTextSize.body)
            .padding(.horizontal, Space.s2).frame(minHeight: MacSize.controlMd + 2)
            .background(selected ? palette.navActive : .clear, in: coreShape(Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        .background { if on { coreShape(Radius.control).fill(palette.navActive) } }
        .accessibilityAddTraits(on ? .isSelected : [])
        .disabled(disabledWhy != nil)
        .help(disabledWhy ?? help)
    }
}

/// "Show 57 More" under a project.
struct SidebarMore: View {
    let count: Int
    let action: () -> Void
    @Environment(\.corePalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s2) {
                Image(systemName: "chevron.down").coreFont(size: MacTextSize.meta, weight: .semibold)
                    .accessibilityHidden(true)
                Text("Show \(count) More")
                Spacer(minLength: 0)
            }
            .coreFont(size: MacTextSize.body).foregroundStyle(palette.text2)
            .padding(.leading, Space.s8 - 2).padding(.trailing, Space.s2).frame(minHeight: MacSize.controlMd)
            .contentShape(Rectangle())
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        .help("Show \(count) more AI sessions of this project")
    }
}

/// The empty, error and filter-miss blocks: an icon, a title, one line and one button that shows its key.
struct SidebarNotice: View {
    let symbol: String
    let title: String
    let line: String
    let action: String
    let key: String
    let run: () -> Void
    @Environment(\.corePalette) private var palette

    var body: some View {
        VStack(spacing: Space.s2) {
            Image(systemName: symbol).coreFont(size: MacTextSize.large, weight: .semibold)
                .foregroundStyle(palette.text2).padding(.bottom, Space.s1).accessibilityHidden(true)
            Text(title).coreFont(size: MacTextSize.title, weight: .semibold).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(line).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(action: run) {
                HStack(spacing: Space.s2) {
                    Text(action)
                    CoreKeycap(key)
                }
            }
            .buttonStyle(CoreButtonStyle(.secondary, size: .medium)).padding(.top, Space.s1)
        }
        .padding(.horizontal, Space.s3).padding(.vertical, Space.s6 + Space.s5).frame(maxWidth: .infinity)
    }
}

/// Seven rows of placeholders while the list loads: they breathe (still under Reduce Motion).
struct SidebarSkeleton: View {
    private static let widths: [CGFloat] = [0.78, 0.62, 0.84, 0.55, 0.7, 0.66, 0.8]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            ForEach(Array(Self.widths.enumerated()), id: \.offset) { _, w in
                VStack(alignment: .leading, spacing: Space.s1 + 2) {
                    GeometryReader { g in CoreSkeleton().frame(width: g.size.width * w, height: 12) }.frame(height: 12)
                    CoreSkeleton().frame(width: 72, height: 9)
                }
                .padding(.leading, Space.s8 - 2)
            }
        }
        .padding(.top, Space.s3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading AI sessions")
    }
}
