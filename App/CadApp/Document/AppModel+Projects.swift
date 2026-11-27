import CadKernel
import SwiftUI
import UIKit

/// The project list's actions (`ProjectsView`, `ProjectStore`). Every
/// project is a file in Projects/; the open one autosaves into its own.
extension AppModel {
    var projectList: [ProjectStore.Project] {
        _ = projectsRevision
        return projects.projects()
    }

    /// The list opens with the open project's picture up to date: the 3D
    /// view is captured first, while it's still on screen.
    func showProjects() {
        flushAutosave()
        captureThumbnail { [weak self] in self?.projectsOpen = true }
    }

    func openProject(_ url: URL) {
        loadProject(at: url)
        projectsOpen = false
    }

    /// A new, empty project, opened.
    func newProject() {
        flushAutosave()
        let url = projects.freeURL(for: "Untitled")
        if let data = try? JSONEncoder().encode(Document()) { try? projects.write(data, to: url) }
        openProject(url)
    }

    func renameProject(_ url: URL, to name: String) {
        let isOpen = url.standardizedFileURL == projectURL.standardizedFileURL
        if isOpen { flushAutosave() }
        do {
            let moved = try projects.rename(url, to: name)
            if isOpen { projectMoved(to: moved) }
        } catch {
            projectError = "Couldn't rename: \(error.localizedDescription)"
        }
        projectsRevision &+= 1
    }

    func duplicateProject(_ url: URL) {
        if url.standardizedFileURL == projectURL.standardizedFileURL { flushAutosave() }
        do { _ = try projects.duplicate(url) } catch {
            projectError = "Couldn't duplicate: \(error.localizedDescription)"
        }
        projectsRevision &+= 1
    }

    /// Deletes a project's file. The open one can go too: the newest other
    /// project opens in its place, or a new one if it was the last.
    func deleteProject(_ url: URL) {
        let isOpen = url.standardizedFileURL == projectURL.standardizedFileURL
        if isOpen {
            flushAutosave()
            if let next = projects.projects().first(where: { $0.url.standardizedFileURL != url.standardizedFileURL }) {
                loadProject(at: next.url)
            } else {
                let fresh = projects.freeURL(for: "Untitled")
                if let data = try? JSONEncoder().encode(Document()) { try? projects.write(data, to: fresh) }
                loadProject(at: fresh)
            }
        }
        do { try projects.delete(url) } catch {
            projectError = "Couldn't delete: \(error.localizedDescription)"
        }
        projectsRevision &+= 1
    }

    // MARK: - Thumbnails

    /// The 3D view as the open project's picture, cropped to the list's
    /// card shape and scaled down.
    func captureThumbnail(then done: @escaping () -> Void) {
        guard let capture = camera.capture else { return done() }
        let url = projectURL, store = projects
        capture { [weak self] image in
            if let image, let thumbnail = Self.thumbnail(from: image) {
                store.saveThumbnail(thumbnail, for: url)
                self?.projectsRevision &+= 1
            }
            done()
        }
    }

    private static func thumbnail(from image: CGImage) -> UIImage? {
        // The middle of the view, 4:3 -- the model is framed in the middle.
        let w = Double(image.width), h = Double(image.height)
        let cropW = min(w, h * 4 / 3), cropH = cropW * 3 / 4
        let rect = CGRect(x: (w - cropW) / 2, y: (h - cropH) / 2, width: cropW, height: cropH).integral
        guard let cropped = image.cropping(to: rect) else { return nil }
        let size = CGSize(width: 480, height: 360)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: cropped).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: - Exports

    /// Where the last export went, for "Saved to Exports" and its Share.
    struct ExportResult: Identifiable {
        let url: URL
        var id: URL { url }
    }
}
