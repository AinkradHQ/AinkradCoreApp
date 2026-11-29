import CoreUI
import SwiftUI

/// The Inbox (AI Sessions v5): a page in the AI Sessions pane with the session sidebar beside it. A header with the title and
/// the tabs, then sections of cards, one per request. ↑ ↓ move the selected card, which answers the keys; Esc closes the page.
/// There is no "Mark All Seen": the Core keeps no seen state for approvals. Reviews hold the plans waiting for a go;
/// uncommitted changes and failed AI sessions have no source here yet.
struct InboxPage: View {
    @Bindable var model: AgentsModel
    @State private var tab = InboxTab.all
    @State private var selectedKey: String?
    @FocusState private var focused: Bool
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce

    private func status(_ r: ApprovalRequest) -> ApprovalRequest.Status {
        r.status(now: Date(), sessionOver: model.sessions.session(r.session)?.over ?? false)
    }

    var body: some View {
        let allPending = model.pending
        let allDecided = model.decided
        let sections = tab.sections(pending: allPending, decided: allDecided, status: status)
        let keys = sections.filter { $0.kind == .answers || $0.kind == .reviews }.flatMap(\.requests).map(\.key)
        let current = selectedKey.flatMap { keys.contains($0) ? $0 : nil } ?? keys.first
        HStack(alignment: .top, spacing: 0) {
            SessionSwitcher(model: model, current: "", inboxOpen: true).frame(width: SessionView.sidebarWidth)
                .padding(.leading, Space.s3).padding(.vertical, Space.s2)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s4) {
                    header(allPending, allDecided)
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: Space.s2) {
                            sectionHeader(section, first: section.id == sections.first?.id)
                            ForEach(section.requests) { r in
                                if section.kind == .answered {
                                    ApprovalCardView(model: model, request: r)
                                } else {
                                    InboxCard(model: model, request: r, selected: r.key == current)
                                        .onTapGesture { selectedKey = r.key }
                                }
                            }
                        }
                    }
                    if sections.isEmpty {
                        Text("Nothing is waiting on you.").foregroundStyle(palette.text2).padding(.vertical, Space.s3)
                    }
                }
                .frame(maxWidth: Space.s8 * 12).frame(maxWidth: .infinity)
                .padding(.horizontal, Space.s5).padding(.vertical, Space.s4)
                .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: sections.map(\.requests.count))
            }
            .scrollIndicators(.never)
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(.downArrow) { move(keys, current, 1) }
            .onKeyPress(.upArrow) { move(keys, current, -1) }
            .onKeyPress(.escape) {
                model.closeInbox()
                return .handled
            }
        }
        .foregroundStyle(palette.text)
        .background(SessionInk.backing)
        .paneLook(AgentPrefs.shared.look)
        .appLookTheme(AgentPrefs.shared.appLook)
        .clipShape(coreShape(Radius.cardMac))
        .accessibilityElement(children: .contain)
        .onAppear { focused = true }
        #if DEBUG
        .onChange(of: model.debugInboxTab, initial: true) { _, t in
            if let t = t.flatMap(InboxTab.init(rawValue:)) { tab = t }
        }
        #endif
    }

    private func header(_ pending: [ApprovalRequest], _ decided: [ApprovalRequest]) -> some View {
        HStack(spacing: Space.s3) {
            Text("Inbox").coreFont(size: MacTextSize.large, weight: .bold).accessibilityAddTraits(.isHeader)
            CoreSegmented(
                "Inbox",
                segments: InboxTab.allCases.map { t in
                    let n = InboxTab.count(t, pending: pending, decided: decided, status: status)
                    return CoreSegment(t, n > 0 ? "\(t.title) \(n)" : t.title)
                }, selection: $tab)
            Spacer(minLength: 0)
        }
    }

    private func sectionHeader(_ s: InboxSection, first: Bool) -> some View {
        HStack(spacing: Space.s1) {
            Text(s.title).coreFont(size: MacTextSize.meta, weight: .semibold).foregroundStyle(palette.text2)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if first, s.kind != .answered, s.kind != .problems {
                Text("Keys act on the selected card ·").coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                CoreKeycap("↑")
                CoreKeycap("↓")
                Text("to move").coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
            }
        }
        .padding(.horizontal, Space.s1)
    }

    private func move(_ keys: [String], _ current: String?, _ step: Int) -> KeyPress.Result {
        guard !keys.isEmpty else { return .ignored }
        let i = current.flatMap { keys.firstIndex(of: $0) } ?? 0
        selectedKey = keys[max(0, min(keys.count - 1, i + step))]
        return .handled
    }
}

/// The account news a banner can tell an admin about, in the Core's push kinds.
private struct AccountTile {
    let kind: String, title: String, sub: String, symbol: String, onSymbol: String
    static let all = [
        AccountTile(
            kind: "account_health", title: "An account stops working", sub: "The provider keeps failing for it.",
            symbol: "exclamationmark.triangle", onSymbol: "exclamationmark.triangle.fill"),
        AccountTile(
            kind: "account_failover", title: "A session moves to another account",
            sub: "An account hit its limit and a run moved on.", symbol: "arrow.triangle.swap",
            onSymbol: "arrow.triangle.swap"),
        AccountTile(
            kind: "account_expired", title: "An account is turned off", sub: "The provider refused its key.",
            symbol: "key", onSymbol: "key.fill"),
    ]
}

/// Settings, Notifications: whether macOS lets Ainkrad show banners, what it tells you about, and where activity shows
/// inside Ainkrad. Saved on this Mac.
struct NotificationsSection: View {
    @Environment(\.coreAccent) private var paneAccent
    @Bindable var model: AgentsModel

    var body: some View {
        let allowed = model.notifierPermission == .allowed
        VStack(alignment: .leading, spacing: Space.s4) {
            permission
            GlassSection(
                "Tell me when", sub: "Banners show while Ainkrad is open.", symbol: "bell.badge.fill",
                hue: GlassInk.red, index: 1
            ) {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: Space.s3), GridItem(.flexible())], spacing: Space.s3
                ) {
                    GlassToggleTile(
                        "An approval is waiting",
                        sub: allowed
                            ? "An AI session asks to use a tool and waits for you." : "Allow banners above first.",
                        symbol: "hand.raised", onSymbol: "hand.raised.fill", isOn: $model.notifyApprovals, fill: true
                    )
                    .disabled(!allowed)
                    if model.isAdmin {
                        ForEach(AccountTile.all, id: \.kind) { t in
                            GlassToggleTile(
                                t.title, sub: allowed ? t.sub : "Allow banners above first.", symbol: t.symbol,
                                onSymbol: t.onSymbol,
                                isOn: Binding(get: { model.notifies(t.kind) }, set: { model.setNotifies(t.kind, $0) }),
                                fill: true
                            )
                            .disabled(!allowed)
                        }
                    }
                }
                BannerPreview()
            }
        }
        .foregroundStyle(GlassInk.primary)
        .task { await model.refreshPermission() }
    }

    private var permission: some View {
        let p = model.notifierPermission
        let hue = p == .allowed ? GlassInk.green : p == .notAsked ? GlassInk.accent(paneAccent) : GlassInk.amber
        return HStack(spacing: Space.s4) {
            IconTile(p == .allowed ? "bell.fill" : "bell.slash.fill", hue: hue, size: 56, bounce: p == .allowed)
                .shadow(color: hue.opacity(0.5), radius: 14)
            VStack(alignment: .leading, spacing: 3) {
                Text(
                    p == .allowed
                        ? "Banners are on" : p == .notAsked ? "Banners aren't set up yet" : "macOS has banners off"
                )
                .coreFont(size: MacTextSize.large, weight: .bold).foregroundStyle(GlassInk.ink(hue))
                Text(
                    p == .allowed
                        ? "macOS shows Ainkrad's banners."
                        : p == .notAsked
                            ? "macOS asks you once. Until then Ainkrad can't show banners."
                            : "Turn them on in System Settings → Notifications → Ainkrad. Ainkrad can't change this itself."
                )
                .foregroundStyle(GlassInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.s3)
            if p == .notAsked {
                AppActionTile(
                    title: "Turn on", symbol: "bell.badge", key: "⏎", hue: GlassInk.accent(paneAccent), prominent: true
                ) {
                    Task { await model.turnOnNotifications() }
                }
                .keyboardShortcut(.defaultAction)
            } else if p == .denied {
                AppActionTile(title: "Open System Settings", symbol: "gearshape", key: "", hue: GlassInk.slate) {
                    NSWorkspace.shared.open(
                        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }
            }
        }
        .padding(Space.s4)
        .background(hue.opacity(0.1), in: coreShape(Radius.cardMac))
        .animation(.smooth(duration: 0.35), value: p)
        .accessibilityElement(children: .contain)
    }
}

/// A picture of the macOS banner an approval produces: the real one is drawn by macOS, this is only a preview of its words.
private struct BannerPreview: View {
    @Environment(\.corePalette) private var palette
    var body: some View {
        HStack(alignment: .top, spacing: Space.s3) {
            AgentMark(harness: "claude")
            VStack(alignment: .leading, spacing: Space.s1 / 2) {
                Text("Claude Code is waiting on you").coreFont(size: MacTextSize.headline, weight: .semibold)
                Text("It wants to use Bash on mac-studio.").foregroundStyle(palette.text2)
            }
            Spacer(minLength: 0)
            Text("now").coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
        }
        .padding(Space.s3).frame(maxWidth: Space.s8 * 12, alignment: .leading)
        .background(GlassInk.sunk(0.25), in: coreShape(Radius.cardMac))
        .help("What an approval banner looks like")
        .accessibilityElement(children: .combine).accessibilityLabel("Preview: Claude Code is waiting on you")
    }
}
