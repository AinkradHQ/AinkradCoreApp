import CoreUI
import SwiftUI

/// The create, told as it happens: the project, its repos, the Brain room and settings, then the Core copying the code.
/// Done steps show a check, the running one breathes with its own bar, later ones wait dimmed. One count per step, from
/// the same numbers the card and the header use: every repo asked for is counted, so a repo the Core refused shows.
struct WizardSetupList: View {
    let creating: CreateProgress?
    let made: ProjectItem?
    let copy: WizardProgress?
    /// The repos the person asked for.
    let requested: Int
    /// Of those, the ones the Core did not add.
    let missed: Int

    enum Phase { case waiting, running, done, warn }

    var body: some View {
        let stage = creating?.stage
        let copied = copy?.ready ?? 0
        let copyTotal = made?.repos.count ?? 0
        VStack(alignment: .leading, spacing: Space.s1) {
            row(
                "Create the project", nil, phase: stage == .project ? .running : .done, value: nil,
                symbol: "square.grid.2x2")
            if requested > 0 {
                let added = creating?.added ?? max(0, requested - missed)
                row(
                    "Add the repos", "\(added) of \(requested)",
                    phase: stage == .project ? .waiting : stage == .repos ? .running : missed > 0 ? .warn : .done,
                    value: Double(added) / Double(requested), symbol: "tray.full")
            }
            row(
                "Brain room and settings", nil,
                phase: stage == .finishing ? .running : made != nil && creating == nil ? .done : .waiting,
                value: nil, symbol: "brain")
            if copyTotal > 0 {
                row(
                    "Copy the code", "\(copied) of \(copyTotal)",
                    phase: creating != nil
                        ? .waiting : copy?.settled == true ? ((copy?.failed ?? 0) > 0 ? .warn : .done) : .running,
                    value: Double(copied) / Double(copyTotal), symbol: "arrow.down.doc")
            }
        }
        .padding(Space.s1)
        .coreWell(radius: Radius.cardMac)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Setup progress")
    }

    private func row(_ title: String, _ count: String?, phase: Phase, value: Double?, symbol: String) -> some View {
        VStack(spacing: 0) {
            CoreRow(title, subtitle: count, symbol: symbol) {
                switch phase {
                case .done: StateBadge("Done", tone: .done, symbol: "checkmark")
                case .warn: StateBadge("Needs you", tone: .warn, symbol: "exclamationmark")
                case .running: StateBadge("Working", tone: .run, symbol: "arrow.triangle.2.circlepath")
                case .waiting: StateBadge("Waiting", tone: .queue, symbol: "clock")
                }
            }
            if phase == .running {
                Group {
                    if let value { CoreMeter(value, label: title) } else { CoreWorkingBar(width: Space.s8 * 3) }
                }
                .padding(.horizontal, Space.s3).padding(.bottom, Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
            }
        }
        .opacity(phase == .waiting ? 0.6 : 1)
        .animation(Motion.out(Motion.ui), value: phase)
    }
}
