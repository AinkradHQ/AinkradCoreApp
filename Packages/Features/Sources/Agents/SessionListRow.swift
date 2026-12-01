import CoreUI
import SwiftUI

/// A project's letter on a tile in its colour (the sidebar's), then its name.
struct ProjectCell: View {
    let name: String?
    @Environment(\.corePalette) private var palette
    @Environment(\.coreAccent) private var accent

    var body: some View {
        HStack(spacing: Space.s2) {
            Text(name.map { $0.prefix(1).uppercased() } ?? "–").coreFont(size: MacTextSize.meta, weight: .bold)
                .foregroundStyle(.white).frame(width: Space.s4 + 2, height: Space.s4 + 2)
                .background(
                    name.map { ProjectHeader.tint($0, accent: GlassInk.accent(accent)) } ?? GlassInk.slate,
                    in: coreShape(Space.s1 + 1)
                )
                .accessibilityHidden(true)
            Text(name ?? "No Project").lineLimit(1).truncationMode(.tail)
        }
    }
}

/// The column heads, over the same widths as the rows.
struct SessionTableHead: View {
    let columns: [SessionTable.Column]
    @Environment(\.corePalette) private var palette

    var body: some View {
        HStack(spacing: SessionTable.gap) {
            Text("AI session").frame(maxWidth: .infinity, alignment: .leading)
            Text("Project").frame(width: SessionTable.project, alignment: .leading)
            if columns.contains(.tool) { cell("Tool", .tool) }
            if columns.contains(.runner) { cell("Runner", .runner) }
            Text("State").frame(width: SessionTable.state, alignment: .leading)
            if columns.contains(.time) { cell("Time", .time, trailing: true) }
            Text("Cost").frame(width: SessionTable.cost, alignment: .trailing)
            if columns.contains(.started) { cell("Started", .started, trailing: true) }
        }
        .coreFont(size: MacTextSize.meta, weight: .semibold).foregroundStyle(palette.text2)
        .padding(.horizontal, Space.s3).frame(height: Space.s6)
        .accessibilityHidden(true)
    }

    private func cell(_ t: String, _ c: SessionTable.Column, trailing: Bool = false) -> some View {
        Text(t).frame(width: SessionTable.width(c), alignment: trailing ? .trailing : .leading)
    }
}

/// One table row. The title is regular weight; the selected row takes the quiet nav fill, a hovered one the quiet hover
/// fill. P pins and E ends from the keyboard; the same two show on the hovered row over the end of the title.
struct SessionTableRow: View {
    let session: AgentSessionInfo
    let title: String
    let project: String?
    let runner: String
    let waiting: Bool
    let pinned: Bool
    let selected: Bool
    let columns: [SessionTable.Column]
    let now: Date
    let onPin: () -> Void
    let onEnd: () -> Void
    @State private var hover = false
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let st = SidebarGroups.stateWord(session, waiting: waiting)
        let tool = AgentWords.toolName(session.harness)
        // What a dropped column would have said goes under the title, so narrow panes lose nothing.
        let sub = [columns.contains(.tool) ? nil : tool, columns.contains(.runner) ? nil : runner].compactMap { $0 }
        HStack(spacing: SessionTable.gap) {
            titleCell(sub: sub.joined(separator: " · "))
            ProjectCell(name: project).frame(width: SessionTable.project, alignment: .leading)
            if columns.contains(.tool) { muted(tool, .tool) }
            if columns.contains(.runner) { muted(runner, .runner) }
            HStack(spacing: Space.s2) {
                StateSquare(kind: st.kind)
                Text(st.word).lineLimit(1).foregroundStyle(st.kind == .needs ? GlassInk.amberInk : palette.text2)
            }
            .frame(width: SessionTable.state, alignment: .leading)
            if columns.contains(.time) {
                muted(SessionTable.duration(session, now: now), .time, trailing: true)
                    .help("From the start to the last activity")
            }
            Text(AgentWords.cost(session.usage?.costMicros) ?? "").monospacedDigit()
                .frame(width: SessionTable.cost, alignment: .trailing)
                .help(AgentWords.exactCost(session.usage?.costMicros) ?? "")
            if columns.contains(.started) {
                muted(SessionTable.started(session.createdAt, now: now), .started, trailing: true)
            }
        }
        .coreFont(size: MacTextSize.body)
        .padding(.horizontal, Space.s3).frame(height: Space.s8 + Space.s1 + 2)
        .background {
            if selected {
                coreShape(Radius.control).fill(palette.navActive)
            } else if hover {
                coreShape(Radius.control).fill(SessionInk.hover)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Motion.calm(Motion.out(Motion.hover), reduce), value: hover)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(tool) on \(runner), \(st.word)")
    }

    private func titleCell(sub: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: Space.s2) {
                if pinned {
                    Image(systemName: "pin.fill").coreFont(size: MacTextSize.floor).foregroundStyle(palette.text2)
                }
                Text(title).lineLimit(1).truncationMode(.tail).help(title)
            }
            if !sub.isEmpty {
                Text(sub).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2).lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Over the end of the title cell on hover, never inserted into the row: nothing shifts (HIG).
        .overlay(alignment: .trailing) {
            if hover {
                HStack(spacing: Space.s1) {
                    mini(pinned ? "Unpin" : "Pin", "P", onPin)
                    if session.live { mini("End…", "E", onEnd) }
                }
                .padding(.leading, Space.s2)
                .background(selected ? palette.navActive : SessionInk.hover, in: coreShape(Radius.control))
                .transition(.opacity)
            }
        }
    }

    private func muted(_ t: String, _ c: SessionTable.Column, trailing: Bool = false) -> some View {
        Text(t).lineLimit(1).truncationMode(.tail).foregroundStyle(palette.text2).monospacedDigit()
            .frame(width: SessionTable.width(c), alignment: trailing ? .trailing : .leading)
    }

    private func mini(_ t: String, _ key: String?, _ run: @escaping () -> Void) -> some View {
        Button(t, action: run).buttonStyle(CoreButtonStyle(.secondary, size: .small)).environment(\.coreKeycap, key)
            .help(key.map { "\(t) (\($0))" } ?? t)
    }
}

/// The well under the table: how many are shown, what they cost today and this month, and the cost per tool.
struct SessionTableFooter: View {
    let shown: Int
    let loaded: Int
    let hasMore: Bool
    let totals: SessionTable.Totals
    let showTools: Bool
    @Environment(\.corePalette) private var palette

    var body: some View {
        HStack(spacing: Space.s4) {
            stat("Showing ", "\(shown)", " of \(loaded)\(hasMore ? "+" : "")")
            if let t = totals.today, let c = AgentWords.cost(t) {
                stat("Today ", c).help("AI sessions started today")
            }
            if let m = totals.month, let c = AgentWords.cost(m) {
                stat("This month ", c).help("AI sessions started this month")
            }
            Spacer(minLength: Space.s2)
            if showTools, !totals.perTool.isEmpty {
                Text(totals.perTool.compactMap { t in AgentWords.cost(t.micros).map { "\(t.tool) \($0)" } }.joined(separator: " · "))
                    .lineLimit(1).truncationMode(.tail).help("Cost per tool, of the AI sessions shown")
            }
        }
        .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
        .padding(.horizontal, Space.s3).frame(minHeight: MacSize.controlLg)
        .coreWell(radius: Radius.control)
        .accessibilityElement(children: .combine)
    }

    private func stat(_ lead: String, _ value: String, _ tail: String = "") -> some View {
        (Text(lead) + Text(value).foregroundColor(palette.text).fontWeight(.semibold) + Text(tail)).lineLimit(1)
    }
}
