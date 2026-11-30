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
                .padding(6)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch shown {
                    case .outliner: OutlinerView(model: model)
                    case .history: HistoryView(model: model)
                    case .constraints: ConstraintsView(model: model)
                    }
                }
                .padding(8)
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
        section("Bodies", add: ("New Folder", "outliner.newFolder", { model.addFolder(in: nil) })) {
            if model.bodies.isEmpty {
                empty("None yet.")
            }
            ForEach(model.doc.bodies(inFolder: nil)) { body in
                bodyRow(body)
            }
            // ROADMAP.md Phase U11: folders -- informal sub-assemblies. U12:
            // folders inside folders, holding sketches and planes too.
            ForEach(model.doc.childFolders(of: nil), id: \.self) { id in
                folderTree(id, depth: 0)
            }
        }
        section("Sketches") {
            let loose = model.sketchRows.filter { model.doc.sketchFolder[$0.id] == nil }
            if loose.isEmpty { empty(model.sketchRows.isEmpty ? "None." : "All in folders.") }
            ForEach(loose) { row in sketchRow(row) }
        }
        section("Views", add: ("Save Current View", "outliner.saveView", { model.saveCurrentView() })) {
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
        }
        section("Planes") {
            ForEach(model.planeRows.filter { model.doc.planeFolder[$0.id] == nil }) { row in
                planeRow(row)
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

    /// "Move to Folder" for anything a folder holds (U12): each folder by its
    /// path, and back to the top level.
    @ViewBuilder
    private func moveToFolderMenu(current: FolderID?, among folders: [FolderID]? = nil, move: @escaping (FolderID?) -> Void) -> some View {
        let choices = folders ?? model.doc.orderedFolders
        if !choices.isEmpty || current != nil {
            Menu("Move to Folder") {
                if current != nil { Button("Top Level") { move(nil) } }
                ForEach(choices.filter { $0 != current }, id: \.self) { id in
                    Button(model.folderPath(id)) { move(id) }
                }
            }
        }
    }

    private func sketchRow(_ row: AppModel.SketchRow) -> some View {
        HStack {
            Image(systemName: "pencil.and.outline").foregroundStyle(.muted)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.name).font(.caption)
                Text(row.isProfile ? "\(row.entityCount) entities, not used yet" : "Used by \(row.usedBy.map { OperationLabel.text(for: $0.operation) } ?? "")")
                    .font(.caption2)
                    .foregroundStyle(.muted)
            }
            Spacer()
            Button {
                if let step = row.usedBy { model.editSketchFeature(step) } else { model.editProfile(row.id) }
            } label: { Image(systemName: "pencil") }
                .buttonStyle(.borderless)
                .disabled(model.activeSketchIsPresent)
                .accessibilityLabel("Edit \(row.name)")
            Menu {
                moveToFolderMenu(current: model.doc.sketchFolder[row.id]) { model.move(sketch: row.id, toFolder: $0) }
                if row.isProfile {
                    Button("Delete", role: .destructive) { model.deleteProfile(row.id) }
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("\(row.name) options")
        }
    }

    private func planeRow(_ row: AppModel.PlaneRow) -> some View {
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
                            moveToFolderMenu(current: model.doc.planeFolder[row.id]) { model.move(plane: row.id, toFolder: $0) }
                            Button("Delete", role: .destructive) { model.deletePlane(row.id) }
                                .disabled(!row.canDelete)
                        } label: { Image(systemName: "ellipsis.circle") }
                            .accessibilityLabel("\(row.name) options")
                    }
                }
    }

    private func bodyRow(_ body: BodySummary) -> some View {
        HStack(spacing: 8) {
            Button { model.toggleBodySelection(body) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cube").foregroundStyle(body.isHidden ? Color.muted : Color.primary)
                    Text(body.name).font(.caption.weight(.semibold))
                        .foregroundStyle(body.isHidden ? Color.muted : Color.primary)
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
                moveToFolderMenu(current: model.doc.bodyFolder[body.base]) { model.move(body, toFolder: $0) }
                Button("Delete", role: .destructive) { model.deleteBody(body) }
            } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("\(body.name) options")
        }
    }

    /// A folder and everything in it -- folders, bodies, sketches, planes --
    /// indented a step per level (U12). Recursive, so type-erased.
    private func folderTree(_ id: FolderID, depth: Int) -> AnyView {
        guard let folder = model.doc.folders[id] else { return AnyView(EmptyView()) }
        let dimmed = model.doc.isFolderHidden(id)
        let indent = CGFloat(depth) * 14
        return AnyView(VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "folder").foregroundStyle(dimmed ? Color.muted : Color.primary)
                Text(folder.name).font(.caption.weight(.semibold)).foregroundStyle(dimmed ? Color.muted : Color.primary)
                    .accessibilityIdentifier("folder.\(folder.name)")
                Spacer()
                Button { model.setFolderHidden(!folder.isHidden, id) } label: {
                    Image(systemName: folder.isHidden ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(folder.isHidden ? "Show \(folder.name)" : "Hide \(folder.name)")
                Menu {
                    Button("Rename") { renameText = folder.name; renaming = .folder(id) }
                    Button("New Folder Inside") { model.addFolder(in: id) }
                    moveToFolderMenu(current: model.doc.folderParent[id], among: model.folderDestinations(for: id)) {
                        model.move(folder: id, into: $0)
                    }
                    Button("Delete Folder", role: .destructive) { model.deleteFolder(id) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("\(folder.name) options")
            }
            .padding(.leading, indent)
            Group {
                ForEach(model.doc.childFolders(of: id), id: \.self) { child in folderTree(child, depth: depth + 1) }
                ForEach(model.doc.bodies(inFolder: id)) { body in bodyRow(body).padding(.leading, indent + 18) }
                ForEach(model.sketchRows.filter { model.doc.sketchFolder[$0.id] == id }) { row in
                    sketchRow(row).padding(.leading, indent + 18)
                }
                ForEach(model.planeRows.filter { model.doc.planeFolder[$0.id] == id }) { row in
                    planeRow(row).padding(.leading, indent + 18)
                }
            }
            .opacity(dimmed ? 0.5 : 1)
        })
    }

    /// A section, its "+" (if it adds anything) at the end of its header --
    /// HANDOFF 6.5.9: "New Folder" and "Save Current View" were rows of their own.
    private func section<Content: View>(_ title: String, add: (label: String, id: String, run: () -> Void)? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.muted)
                Spacer()
                if let add {
                    Button(action: add.run) { Image(systemName: "plus").font(.caption.weight(.semibold)) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(add.label)
                        .accessibilityIdentifier(add.id)
                }
            }
            content()
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// Every step in the order it was made (doc SS9). Phase U7 makes a step tap
/// reopen it with its settings; until then extrusions open their editor and
/// sketch-based steps can reopen their sketch.
struct HistoryView: View {
    @ObservedObject var model: AppModel
    @State private var showOthers = false

    var body: some View {
        // The filter is an icon at the end of the header (HANDOFF 6.5.9: a
        // Toggle row of its own).
        HStack {
            Text("STEPS").font(.system(size: 10, weight: .semibold)).foregroundStyle(.muted)
            Spacer()
            Button { model.historyFilterOn.toggle() } label: {
                Image(systemName: model.historyFilterOn ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Only the selection's steps")
            .accessibilityValue(model.historyFilterOn ? "on" : "off")
            .accessibilityIdentifier("history.filter")
        }
        if model.historyRows.isEmpty {
            Text("Nothing yet.").font(.caption).foregroundStyle(.muted)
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
                    Text("Other steps (\(others.count))").font(.caption).foregroundStyle(.muted)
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
                Text("\(row.index)").font(.caption2.monospacedDigit()).foregroundStyle(.muted).frame(width: 20, alignment: .trailing)
                Button {
                    model.openStep(step.nodeID)
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(OperationLabel.text(for: step.operation)).font(.caption)
                        if let body = row.bodyName { Text(body).font(.caption2).foregroundStyle(.muted) }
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
        if let freedom = model.sketchFreedom {
            // How much is left to pin down (HANDOFF 6.6.2).
            Label(freedom, systemImage: freedom == "Fully defined" ? "checkmark.seal.fill" : "arrow.up.and.down.and.arrow.left.and.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(freedom == "Fully defined" ? Color.green : Color.secondary)
                .accessibilityIdentifier("sketch.freedom")
        }
        if rows.isEmpty {
            Text("No constraints yet -- they're added as you draw, or from the Smart menu.")
                .font(.caption).foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(rows) { row in
            let selected = model.selection.constraints.contains(row.id)
            HStack(spacing: 8) {
                Button { model.selectConstraint(row.id) } label: {
                    HStack(spacing: 6) {
                        Text(row.symbol).font(.system(size: 12, weight: .bold)).frame(width: 22)
                        Text(row.title).font(.caption)
                        if model.conflictingConstraints.contains(row.id) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.red)
                                .accessibilityLabel("conflicting")
                        }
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
