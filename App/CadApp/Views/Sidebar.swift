import SwiftUI
import CadKernel

/// ROADMAP.md Phase U2 (and U6's item 2): the right sidebar -- Outliner and
/// History, collapsed by default (UI design doc SS3/SS9). It slides over the
/// canvas rather than pushing it aside, so opening it never re-lays the view.
/// Replaces the Tool / Features / Extrusions / Info tabs.
struct Sidebar: View {
    @ObservedObject var model: AppModel
    @Binding var page: SidebarPage

    enum SidebarPage: String, CaseIterable, Identifiable {
        /// Constraints only while a sketch is open (ROADMAP.md Phase U9).
        case outliner, history, constraints
        var id: String { rawValue }
    }

    var body: some View {
        let sketching = model.activeSketchIsPresent
        let shown = page == .constraints && !sketching ? .outliner : page
        VStack(spacing: 0) {
            SegmentedButtons(
                selection: Binding(get: { shown }, set: { page = $0 }),
                options: [.init(value: .outliner, title: "Outliner"), .init(value: .history, title: "History")]
                    + (sketching ? [.init(value: .constraints, title: "Constraints")] : []))
                .padding(10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch shown {
                    case .outliner: OutlinerView(model: model)
                    case .history: HistoryView(model: model)
                    case .constraints: ConstraintsView(model: model)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityIdentifier("sidebar")
    }
}

/// Bodies, sketches and planes. Selecting a row selects in the canvas and
/// vice versa (doc SS9); each row can be shown/hidden, renamed, zoomed to and
/// deleted where that makes sense.
struct OutlinerView: View {
    @ObservedObject var model: AppModel
    @State private var renaming: RenameTarget?
    @State private var renameText = ""

    enum RenameTarget: Identifiable {
        case body(BodySummary)
        case plane(DatumID)
        case folder(FolderID)
        case view(UUID)
        var id: String {
            switch self {
            case .body(let b): return "b" + b.base.uuid.uuidString
            case .plane(let p): return "p" + p.uuid.uuidString
            case .folder(let f): return "f" + f.uuid.uuidString
            case .view(let v): return "v" + v.uuidString
            }
        }
    }

    var body: some View {
        section("Bodies") {
            if model.bodies.isEmpty {
                empty("No bodies yet -- Create a Box or Cylinder, or Sketch and extrude.")
            }
            ForEach(model.doc.bodies(inFolder: nil)) { body in
                bodyRow(body)
            }
            // ROADMAP.md Phase U11: folders -- informal sub-assemblies.
            ForEach(model.doc.orderedFolders, id: \.self) { id in
                if let folder = model.doc.folders[id] { folderRows(id, folder) }
            }
        }
        section("Sketches") {
            if model.sketchRows.isEmpty { empty("No sketches.") }
            ForEach(model.sketchRows) { row in
                HStack {
                    Image(systemName: "pencil.and.outline").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.name).font(.caption)
                        Text(row.isProfile ? "\(row.entityCount) entities, not used yet" : "Used by \(row.usedBy.map { OperationLabel.text(for: $0.operation) } ?? "")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        if let step = row.usedBy { model.editSketchFeature(step) } else { model.editProfile(row.id) }
                    } label: { Image(systemName: "pencil") }
                        .buttonStyle(.borderless)
                        .disabled(model.activeSketchIsPresent)
                        .accessibilityLabel("Edit \(row.name)")
                    if row.isProfile {
                        Button(role: .destructive) { model.deleteProfile(row.id) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Delete \(row.name)")
                    }
                }
            }
        }
        section("Views") {
            // ROADMAP.md Phase U11: saved views (camera + section).
            ForEach(model.doc.savedViews) { view in
                HStack {
                    Button { model.restoreView(view.id) } label: {
                        Label(view.name, systemImage: view.section == nil ? "camera" : "camera.metering.partial")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("view.\(view.name)")
                    Spacer()
                    Menu {
                        Button("Rename") { renameText = view.name; renaming = .view(view.id) }
                        Button("Delete", role: .destructive) { model.deleteView(view.id) }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("\(view.name) options")
                }
            }
            Button { model.saveCurrentView() } label: { Label("Save Current View", systemImage: "plus").font(.caption) }
                .buttonStyle(.borderless)
        }
        section("Planes") {
            ForEach(model.planeRows) { row in
                HStack {
                    Button { model.togglePlaneSelection(row.id) } label: {
                        Label(row.name, systemImage: "square.dashed")
                            .font(.caption)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(model.isSelected(plane: row.id) ? Color.accentColor.opacity(0.25) : .clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("plane.\(row.name)")
                    Spacer()
                    if !row.isBuiltIn {
                        Menu {
                            Button("Rename") { renameText = row.name; renaming = .plane(row.id) }
                            Button("Delete", role: .destructive) { model.deletePlane(row.id) }
                                .disabled(!row.canDelete)
                        } label: { Image(systemName: "ellipsis.circle") }
                            .accessibilityLabel("\(row.name) options")
                    }
                }
            }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                switch renaming {
                case .body(let b)?: model.rename(b, to: renameText)
                case .plane(let p)?: model.renamePlane(p, to: renameText)
                case .folder(let f)?: model.renameFolder(f, to: renameText)
                case .view(let v)?: model.renameView(v, to: renameText)
                case nil: break
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func bodyRow(_ body: BodySummary) -> some View {
        HStack(spacing: 8) {
            Button { model.toggleBodySelection(body) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cube").foregroundStyle(body.isHidden ? .secondary : .primary)
                    Text(body.name).font(.caption.weight(.semibold))
                        .foregroundStyle(body.isHidden ? .secondary : .primary)
                }
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(model.isSelected(body) ? Color.accentColor.opacity(0.25) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(body.name)
            .accessibilityAddTraits(model.isSelected(body) ? .isSelected : [])
            Spacer()
            Button { model.setHidden(!body.isHidden, body: body) } label: {
                Image(systemName: body.isHidden ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(body.isHidden ? "Show \(body.name)" : "Hide \(body.name)")
            Menu {
                Button("Zoom To") { model.zoomTo(body) }
                Button("Rename") { renameText = body.name; renaming = .body(body) }
                if !model.doc.orderedFolders.isEmpty {
                    Menu("Move to Folder") {
                        Button("No Folder") { model.move(body, toFolder: nil) }
                        ForEach(model.doc.orderedFolders, id: \.self) { id in
                            Button(model.doc.folders[id]?.name ?? "Folder") { model.move(body, toFolder: id) }
                        }
                    }
                }
                Button("Delete", role: .destructive) { model.deleteBody(body) }
            } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("\(body.name) options")
        }
    }

    @ViewBuilder
    private func folderRows(_ id: FolderID, _ folder: Folder) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder").foregroundStyle(folder.isHidden ? .secondary : .primary)
            Text(folder.name).font(.caption.weight(.semibold)).foregroundStyle(folder.isHidden ? .secondary : .primary)
                .accessibilityIdentifier("folder.\(folder.name)")
            Spacer()
            Button { model.setFolderHidden(!folder.isHidden, id) } label: {
                Image(systemName: folder.isHidden ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(folder.isHidden ? "Show \(folder.name)" : "Hide \(folder.name)")
            Menu {
                Button("Rename") { renameText = folder.name; renaming = .folder(id) }
                Button("Delete Folder", role: .destructive) { model.deleteFolder(id) }
            } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("\(folder.name) options")
        }
        ForEach(model.doc.bodies(inFolder: id)) { body in
            bodyRow(body).padding(.leading, 18).opacity(folder.isHidden ? 0.5 : 1)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Every step in the order it was made (doc SS9). Phase U7 makes a step tap
/// reopen it with its settings; until then extrusions open their editor and
/// sketch-based steps can reopen their sketch.
struct HistoryView: View {
    @ObservedObject var model: AppModel
    @State private var showOthers = false

    var body: some View {
        Toggle("Only the selection's steps", isOn: $model.historyFilterOn)
            .font(.caption)
        if model.historyRows.isEmpty {
            Text("Nothing yet.").font(.caption).foregroundStyle(.secondary)
        }
        if let relevant = model.historyRelevance {
            // ⚠ prototype (UI design doc SS9): steps unrelated to the
            // selected body fold into one group.
            ForEach(model.historyRows.filter { relevant.contains($0.id) }) { row in
                HistoryRowView(model: model, row: row)
            }
            let others = model.historyRows.filter { !relevant.contains($0.id) }
            if !others.isEmpty {
                DisclosureGroup(isExpanded: $showOthers) {
                    ForEach(others) { row in HistoryRowView(model: model, row: row) }
                } label: {
                    Text("Other steps (\(others.count))").font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("history.others")
            }
        } else {
            ForEach(model.historyRows) { row in
                HistoryRowView(model: model, row: row)
            }
        }
    }
}

struct HistoryRowView: View {
    @ObservedObject var model: AppModel
    let row: AppModel.HistoryRow

    var body: some View {
        let step = row.step
        let selected = model.selectedExtrudeID == step.nodeID || model.editingStepID == step.nodeID
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("\(row.index)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20, alignment: .trailing)
                Button {
                    model.openStep(step.nodeID)
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(OperationLabel.text(for: step.operation)).font(.caption)
                        if let body = row.bodyName { Text(body).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("history.step.\(row.index)")
                Spacer()
                if OperationLabel.isSketchBased(step.operation) {
                    Button { model.editSketchFeature(step) } label: { Image(systemName: "pencil") }
                        .buttonStyle(.borderless)
                        .disabled(model.activeSketchIsPresent)
                }
                Button(role: .destructive) { model.removeStep(step.nodeID) } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove step")
            }
            if let error = model.evaluationErrors[step.nodeID] {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                if case .fillet = step.operation {
                    Button("Try chamfer instead") { model.convertToChamfer(step.nodeID) }
                        .font(.caption2)
                }
            }
            if let diagnostic = model.evaluationDiagnostics[step.nodeID] {
                Text(diagnostic)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(4)
        .background(selected ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// The open sketch's constraints (ROADMAP.md Phase U9; UI design doc SS5:
/// "Constraint glyphs show in a panel on the right and next to the
/// geometry"): tap one to select it on the canvas, switch it off without
/// losing it, or delete it.
struct ConstraintsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let rows = model.constraintRows
        if rows.isEmpty {
            Text("No constraints yet -- they're added as you draw, or from the Smart menu.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(rows) { row in
            let selected = model.selection.constraints.contains(row.id)
            HStack(spacing: 8) {
                Button { model.selectConstraint(row.id) } label: {
                    HStack(spacing: 6) {
                        Text(row.symbol).font(.system(size: 12, weight: .bold)).frame(width: 22)
                        Text(row.title).font(.caption)
                    }
                    .opacity(row.suppressed ? 0.45 : 1)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(selected ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.title)
                .accessibilityIdentifier("constraint.\(row.title)")
                Spacer()
                Button { model.toggleSuppressed(row.id) } label: {
                    Image(systemName: row.suppressed ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(row.suppressed ? "Turn on \(row.title)" : "Turn off \(row.title)")
                Button(role: .destructive) { model.deleteConstraint(row.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Delete \(row.title)")
            }
        }
    }
}
