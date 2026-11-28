import CoreUI
import SwiftUI

/// The project's secrets, as a list on one grid: name, when it was set, a menu. A secret the setup asks for and nobody set yet
/// has its Set… in view; the rest (Replace…, Delete…) is in the row menu. It lives in the Environment tab (and in the earlier
/// Run page of a Core without configurations): secrets are values a run is given, like the environment's variables.
struct SecretsIsland: View {
    let model: ProjectsModel
    let project: ProjectItem
    let run: RunPageModel

    var body: some View {
        let rows = run.secretRows
        RunSection(
            title: "Secrets", sub: rows.isEmpty ? nil : "\(rows.count)", symbol: "key",
            accessory: {
                Button {
                    RunDialogs.openSecret(run, project: project, name: nil, replacing: false)
                } label: {
                    Label("Add…", systemImage: "plus")
                }
                .buttonStyle(CoreButtonStyle(.secondary))
                .disabled(model.readOnly || !run.loaded)
                .help("Add a secret the setup can use as ${secret:NAME}")
                .accessibilityIdentifier("project-add-secret")
            }
        ) {
            VStack(alignment: .leading, spacing: Space.s3) {
                if rows.isEmpty {
                    Text("No secrets yet. The setup asks for one by writing ${secret:NAME}; add it here.")
                        .foregroundStyle(GlassInk.secondary).fixedSize(horizontal: false, vertical: true)
                }
                GlassScroll {
                    VStack(spacing: Space.s1) {
                        ForEach(rows) { r in
                            SecretRowView(model: model, project: project, run: run, row: r)
                                .transition(.opacity)
                        }
                        Text("Sealed in the Core and given to the run at start. Never shown again.")
                            .foregroundStyle(GlassInk.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Space.s2).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .animation(Motion.out(Motion.ui), value: rows.map(\.name))
                }
            }
        }
    }
}

private struct SecretRowView: View {
    let model: ProjectsModel
    let project: ProjectItem
    let run: RunPageModel
    let row: RunPageModel.SecretRow
    @State private var open = false

    private var kind: String? {
        guard let k = row.item?.kind, k != "text" else { return nil }
        return SecretSheet.kinds.first { $0.value == k }?.title ?? k
    }

    private var detail: String? {
        guard let at = row.item?.updatedAt else { return nil }
        return "Set \(PickRepo.ago(at, model.now()))\(kind.map { " · \($0)" } ?? "")"
    }

    var body: some View {
        CoreRow(row.name, subtitle: detail, symbol: "key") {
            if row.item == nil {
                StateBadge("Not set", tone: .fail, symbol: "exclamationmark.triangle")
                Button("Set…") {
                    RunDialogs.openSecret(run, project: project, name: row.name, replacing: false)
                }
                .buttonStyle(CoreButtonStyle(.secondary, size: .small)).disabled(model.readOnly).fixedSize()
                .accessibilityLabel("Set \(row.name)")
            } else {
                CoreDropdown(items: items, isPresented: $open) {
                    Image(systemName: "ellipsis").frame(width: MacSize.controlMd, height: MacSize.controlMd)
                }
                .accessibilityLabel("More for \(row.name)")
            }
        }
    }

    private var items: [CoreDropdownItem] {
        [
            CoreDropdownItem("Replace…", symbol: "arrow.triangle.2.circlepath", enabled: !model.readOnly) {
                RunDialogs.openSecret(
                    run, project: project, name: row.name, replacing: true, kind: row.item?.kind ?? "text")
            },
            CoreDropdownItem("Delete…", symbol: "trash", destructive: true, enabled: !model.readOnly) {
                RunDialogs.confirmDelete(run, project: project, name: row.name)
            },
        ]
    }
}
