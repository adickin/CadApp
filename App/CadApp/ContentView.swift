import SwiftUI
import CadKernel

struct ContentView: View {
    @StateObject private var model = AppModel()
    @State private var shareURL: URL?
    @State private var exportError: String?

    var body: some View {
        HStack(spacing: 0) {
            MetalView(
                mesh: model.mesh,
                edges: model.edges,
                sketchPolylines: model.sketchPolylines,
                toolMode: model.toolMode,
                sketchDatum: model.sketchDatum,
                onPick: { model.handlePick($0) },
                onCameraDistanceChanged: { model.updateAdaptiveTessellation(cameraDistance: $0) },
                onSketchTouchBegan: { model.sketchTouchBegan($0) },
                onSketchTouchMoved: { model.sketchTouchMoved($0) },
                onSketchTouchEnded: { model.sketchTouchEnded($0) },
                onSketchTouchCancelled: { model.sketchTouchCancelled() }
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    featuresSection

                    Divider()

                    sketchSection

                    Divider()

                    addBodySection

                    if model.stagedBody != nil {
                        Divider()
                        stagedBodySection
                    }

                    Divider()

                    filletChamferSection

                    Divider()

                    Text("Selection").font(.headline)
                    Text(model.selectionLabel ?? "(none)")
                        .font(.caption)
                        .foregroundStyle(model.selectionLabel == nil ? .secondary : .primary)

                    Divider()

                    HStack {
                        Button("Undo") { model.undo() }
                            .disabled(!model.canUndo)
                        Button("Redo") { model.redo() }
                            .disabled(!model.canRedo)
                    }

                    Divider()

                    Button("Export STEP") { export(model.exportSTEP) }
                    Button("Export STL") { export(model.exportSTL) }

                    if let exportError {
                        Text(exportError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 300)
            .background(.regularMaterial)
        }
        .sheet(item: Binding(
            get: { shareURL.map { IdentifiableURL(url: $0) } },
            set: { shareURL = $0?.url }
        )) { wrapped in
            ShareSheet(url: wrapped.url)
        }
    }

    // MARK: - Features (ROADMAP.md Phase 5: the appendable feature timeline)

    @ViewBuilder
    private var featuresSection: some View {
        Text("Features").font(.headline)

        if model.features.isEmpty {
            Text("No features yet -- add a body below.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        ForEach(Array(model.features.enumerated()), id: \.element.id) { index, step in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(Self.label(for: step.operation))
                        .font(.caption)
                    Spacer()
                    if isSketchBased(step.operation) {
                        Button {
                            model.editSketchFeature(step)
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                    }
                    if index == model.features.count - 1 {
                        Button(role: .destructive) {
                            model.deleteLastFeature()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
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
            .padding(.vertical, 2)
        }
    }

    private func isSketchBased(_ operation: CadKernel.Operation) -> Bool {
        switch operation {
        case .extrude, .revolve: return true
        default: return false
        }
    }

    private static func label(for operation: CadKernel.Operation) -> String {
        switch operation {
        case .box(_, let size, _):
            return "Box \(Int(size.x))\u{00D7}\(Int(size.y))\u{00D7}\(Int(size.z))"
        case .cylinder(_, _, let radius, let height):
            return "Cylinder r=\(radius) h=\(height)"
        case .extrude(_, let distance, _):
            return "Extrude \(distance)"
        case .revolve(_, _, let angle):
            return "Revolve \(angle)\u{00B0}"
        case .boolean(let op, _, _):
            return "Boolean \(op)"
        case .fillet(_, let radius):
            return "Fillet r=\(radius)"
        case .chamfer(_, let distance, _):
            return "Chamfer d=\(distance)"
        case .transform:
            return "Transform"
        }
    }

    // MARK: - Sketch (ROADMAP.md Phase 4, extended Phase 5: dimensioning + re-edit)

    @ViewBuilder
    private var sketchSection: some View {
        Text("Sketch").font(.headline)

        if model.activeSketchIsPresent {
            HStack {
                toolButton("Line", .line)
                toolButton("Rect", .rectangle)
                toolButton("Circle", .circle)
            }

            if let selected = model.selectedSketchEntity {
                HStack {
                    labeledField("Dimension", value: $model.dimensionValue)
                    Button("Set") { model.commitDimension() }
                }
                .id(selected)
            }

            Picker("Result", selection: $model.sketchOpMode) {
                Text("Extrude").tag(SketchOpMode.extrude)
                Text("Revolve").tag(SketchOpMode.revolve)
            }
            .pickerStyle(.segmented)

            if model.sketchOpMode == .extrude {
                labeledField("Extrude distance", value: $model.extrudeDistance)
            } else {
                labeledField("Revolve angle", value: $model.revolveAngle)
            }

            HStack {
                Button(model.isEditingExistingSketch ? "Update" : "Commit") { model.commitSketchOperation() }
                Button("Cancel", role: .destructive) { model.cancelSketch() }
            }

            if let sketchErrorMessage = model.sketchErrorMessage {
                Text(sketchErrorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Button("New Sketch") { model.beginSketch() }
        }
    }

    private func toolButton(_ title: String, _ mode: ToolMode) -> some View {
        Button(title) { model.selectTool(mode) }
            .buttonStyle(.bordered)
            .tint(model.toolMode == mode ? .accentColor : .secondary)
    }

    // MARK: - Add body (Phase 5)

    @ViewBuilder
    private var addBodySection: some View {
        Text(model.features.isEmpty ? "Add Body" : "Add Second Body").font(.headline)

        Text("Box").font(.caption).foregroundStyle(.secondary)
        labeledField("Width (X)", value: $model.newBoxSize.x)
        labeledField("Depth (Y)", value: $model.newBoxSize.y)
        labeledField("Height (Z)", value: $model.newBoxSize.z)
        Button("Add Box") { model.addPrimitive(.box) }

        Text("Cylinder").font(.caption).foregroundStyle(.secondary)
        labeledField("Radius", value: $model.newCylinderRadius)
        labeledField("Height", value: $model.newCylinderHeight)
        Button("Add Cylinder") { model.addPrimitive(.cylinder) }
    }

    // MARK: - Staged body + boolean (Phase 5)

    @ViewBuilder
    private var stagedBodySection: some View {
        Text("Staged Body").font(.headline)
        if let stagedBody = model.stagedBody {
            Text(Self.label(for: stagedBody.operation))
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Button(model.isPreviewingStagedBody ? "Back to Body" : "Preview Staged Body") {
            model.togglePreviewStagedBody()
        }

        Picker("Combine", selection: $booleanOp) {
            Text("Union").tag(BooleanOp.union)
            Text("Subtract").tag(BooleanOp.subtract)
            Text("Intersect").tag(BooleanOp.intersect)
        }
        .pickerStyle(.segmented)

        HStack {
            Button("Combine") { model.combineWithStagedBody(booleanOp) }
            Button("Discard", role: .destructive) { model.discardStagedBody() }
        }
    }

    // MARK: - Fillet/Chamfer (Phase 5)

    @ViewBuilder
    private var filletChamferSection: some View {
        Text("Fillet / Chamfer").font(.headline)

        Picker("Kind", selection: $model.filletChamferKind) {
            Text("Fillet").tag(FilletChamferKind.fillet)
            Text("Chamfer").tag(FilletChamferKind.chamfer)
        }
        .pickerStyle(.segmented)

        labeledField(model.filletChamferKind == .fillet ? "Radius" : "Distance", value: $model.filletChamferValue)

        Picker("Edges", selection: $model.edgeSelectionMode) {
            Text("All edges").tag(EdgeSelectionMode.all)
            Text("Tap to select").tag(EdgeSelectionMode.tapToSelect)
        }
        .pickerStyle(.segmented)

        if model.edgeSelectionMode == .tapToSelect {
            Text(model.pickedEdgePoint == nil ? "Tap an edge in the viewport" : "Edge selected")
                .font(.caption)
                .foregroundStyle(model.pickedEdgePoint == nil ? .secondary : .primary)
        }

        Button("Apply") { model.applyFilletOrChamfer() }
            .disabled(model.features.isEmpty || (model.edgeSelectionMode == .tapToSelect && model.pickedEdgePoint == nil))
    }

    @State private var booleanOp: BooleanOp = .subtract

    private func labeledField(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            // Typed numeric input per cad-app-design.md SS7.5: "never make
            // the user drag to hit 18.00mm."
            TextField(title, value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.decimalPad)
        }
    }

    private func export(_ makeURL: () throws -> URL) {
        do {
            shareURL = try makeURL()
            exportError = nil
        } catch {
            exportError = "\(error)"
        }
    }
}

private struct IdentifiableURL: Identifiable {
    let url: URL
    var id: URL { url }
}

#Preview {
    ContentView()
}
