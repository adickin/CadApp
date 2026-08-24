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
                onPick: { model.handlePick($0) },
                onCameraDistanceChanged: { model.updateAdaptiveTessellation(cameraDistance: $0) }
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Box").font(.headline)
                    labeledField("Width (X)", value: $model.boxSize.x)
                    labeledField("Depth (Y)", value: $model.boxSize.y)
                    labeledField("Height (Z)", value: $model.boxSize.z)

                    Divider()

                    Text("Fillet").font(.headline)
                    labeledField("Radius (all edges)", value: $model.filletRadius)

                    Divider()

                    // Phase 3 (ROADMAP.md): tap a face/edge in the viewport
                    // to confirm ID-buffer picking is wired end to end.
                    // Not connected to any document mutation yet -- that's
                    // Phase 5's "full operations" scope.
                    Text("Selection").font(.headline)
                    Text(model.selectionLabel ?? "(none)")
                        .font(.caption)
                        .foregroundStyle(model.selectionLabel == nil ? .secondary : .primary)

                    if let errorMessage = model.errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }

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
            .frame(width: 260)
            .background(.regularMaterial)
        }
        .onChange(of: model.boxSize) { _, _ in model.reevaluate() }
        .onChange(of: model.filletRadius) { _, _ in model.reevaluate() }
        .sheet(item: Binding(
            get: { shareURL.map { IdentifiableURL(url: $0) } },
            set: { shareURL = $0?.url }
        )) { wrapped in
            ShareSheet(url: wrapped.url)
        }
    }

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
