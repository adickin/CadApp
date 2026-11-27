import SwiftUI
import UIKit

/// The project list (Adam: "in the app, a nice project list you can choose
/// from"): a card per project -- its picture, name and when it last changed
/// -- the open one marked. Tap to open; the ⋯ on a card renames, duplicates,
/// shares or deletes it. Every project is a file in Files › CadApp › Projects.
struct ProjectsView: View {
    @ObservedObject var model: AppModel
    @State private var renaming: URL?
    @State private var renameText = ""
    @State private var deleting: URL?
    @State private var sharing: URL?

    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 16)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    newCard
                    ForEach(model.projectList) { project in
                        card(project)
                    }
                }
                .padding(16)
                Text("Projects are in the Files app: \(Self.filesLocation) › Projects. Exports go to Exports beside it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
            }
            .navigationTitle("Projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { model.projectsOpen = false }
                        .accessibilityIdentifier("projects.done")
                }
            }
        }
        .alert("Rename Project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
                .accessibilityIdentifier("projects.renameField")
            Button("Rename") {
                if let url = renaming { model.renameProject(url, to: renameText) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Delete this project?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let url = deleting { model.deleteProject(url) }
                deleting = nil
            }
        } message: {
            Text("Its file is removed from Projects. This can't be undone.")
        }
        .alert("Projects", isPresented: Binding(get: { model.projectError != nil }, set: { if !$0 { model.projectError = nil } })) {
            Button("OK", role: .cancel) { model.projectError = nil }
        } message: {
            Text(model.projectError ?? "")
        }
        .sheet(item: Binding(get: { sharing.map { IdentifiableURL(url: $0) } }, set: { sharing = $0?.url })) { wrapped in
            ShareSheet(url: wrapped.url)
        }
    }

    /// "On My iPhone › CadApp" -- what Files calls the app's folder.
    static var filesLocation: String {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "CadApp"
        return "On My \(device) › \(app)"
    }

    private var newCard: some View {
        Button { model.newProject() } label: {
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                    .foregroundStyle(.secondary)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .overlay(Image(systemName: "plus").font(.system(size: 28, weight: .medium)))
                Text("New Project").font(.subheadline.weight(.semibold))
                Text(" ").font(.caption) // lines up with the cards' dates
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("projects.new")
    }

    private func card(_ project: ProjectStore.Project) -> some View {
        let isOpen = project.url.standardizedFileURL == model.projectURL.standardizedFileURL
        return VStack(alignment: .leading, spacing: 6) {
            Button { model.openProject(project.url) } label: {
                thumbnail(project)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(isOpen ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: isOpen ? 3 : 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(project.name)")
            .accessibilityIdentifier("project.\(project.name)")
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(isOpen ? "Open" : project.modified.formatted(.relative(presentation: .named)))
                        .font(.caption).foregroundStyle(isOpen ? Color.accentColor : .secondary)
                }
                Spacer(minLength: 4)
                Menu {
                    Button("Rename…", systemImage: "pencil") { renameText = project.name; renaming = project.url }
                    Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicateProject(project.url) }
                    Button("Share…", systemImage: "square.and.arrow.up") {
                        if isOpen { model.flushAutosave() }
                        sharing = project.url
                    }
                    Divider()
                    Button("Delete…", systemImage: "trash", role: .destructive) { deleting = project.url }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 20)).frame(width: 36, height: 32)
                }
                .accessibilityLabel("\(project.name) options")
            }
        }
    }

    @ViewBuilder
    private func thumbnail(_ project: ProjectStore.Project) -> some View {
        let _ = model.projectsRevision // a new picture shows when it's saved
        if let image = model.projects.thumbnail(for: project.url) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(4 / 3, contentMode: .fill)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        } else {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(red: 0.13, green: 0.14, blue: 0.16))
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay(Image(systemName: "cube").font(.system(size: 30)).foregroundStyle(.white.opacity(0.4)))
        }
    }
}
