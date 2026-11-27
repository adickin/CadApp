import Foundation
import UIKit

/// Where projects and exports live (Adam: "in the app a nice project list;
/// in the Files app a folder with all our app data -- the projects, and
/// another folder for model exports, so the place exports go is easy to find").
///
/// The app's Documents folder is shown in Files (On My iPhone › CadApp;
/// `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`):
///
///     Projects/<name>.icad   one per project -- the whole document, JSON
///     Exports/<name>.step    what Export writes, named after the project
///
/// A project *is* its file: the name is the file name, the list is what's in
/// the folder (a file copied in through Files shows up), and renaming one in
/// Files renames it here. Thumbnails are kept out of sight in Application
/// Support, by file name.
struct ProjectStore {
    let root: URL

    var projectsFolder: URL { root.appendingPathComponent("Projects", isDirectory: true) }
    var exportsFolder: URL { root.appendingPathComponent("Exports", isDirectory: true) }
    let thumbnailsFolder: URL

    static let fileExtension = "icad"

    struct Project: Identifiable, Equatable {
        let url: URL
        let modified: Date
        var id: URL { url }
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    /// The real store, or -- for `-freshDocument` (UI tests) -- an empty
    /// one in temporary storage, so a test run never touches real projects
    /// nor inherits the last run's.
    static func standard() -> ProjectStore {
        let fm = FileManager.default
        if ProcessInfo.processInfo.arguments.contains("-freshDocument") {
            let temp = fm.temporaryDirectory.appendingPathComponent("UITestProjects", isDirectory: true)
            try? fm.removeItem(at: temp)
            return ProjectStore(root: temp, thumbnailsFolder: temp.appendingPathComponent("Thumbnails", isDirectory: true))
        }
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ProjectStore(root: documents, thumbnailsFolder: support.appendingPathComponent("Thumbnails", isDirectory: true))
    }

    /// Makes the folders, and moves the single autosave the app had before
    /// projects (Documents/Autosave.icad) in as the first project, so the
    /// model on screen isn't lost.
    func prepare() {
        let fm = FileManager.default
        for folder in [projectsFolder, exportsFolder, thumbnailsFolder] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let old = root.appendingPathComponent("Autosave.icad")
        if fm.fileExists(atPath: old.path) {
            try? fm.moveItem(at: old, to: freeURL(for: "My Project"))
        }
    }

    /// Every project, most recently changed first.
    func projects() -> [Project] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: projectsFolder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { $0.pathExtension.lowercased() == Self.fileExtension }
            .map { url in
                let date = (try? url.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
                return Project(url: url, modified: date)
            }
            .sorted { $0.modified > $1.modified }
    }

    // MARK: - Names

    /// A file name from what was typed: no path separators, not empty.
    static func cleanName(_ name: String) -> String {
        let cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = cleaned.hasPrefix(".") ? String(cleaned.drop { $0 == "." }) : cleaned
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    /// `name`.icad, or `name 2`.icad and so on if that's taken.
    func freeURL(for name: String, excluding current: URL? = nil) -> URL {
        let base = Self.cleanName(name)
        var candidate = base
        var n = 2
        while true {
            let url = projectsFolder.appendingPathComponent(candidate).appendingPathExtension(Self.fileExtension)
            let taken = FileManager.default.fileExists(atPath: url.path)
            if !taken || url.standardizedFileURL == current?.standardizedFileURL { return url }
            candidate = "\(base) \(n)"
            n += 1
        }
    }

    // MARK: - Files

    func read(_ url: URL) throws -> Data { try Data(contentsOf: url) }

    func write(_ data: Data, to url: URL) throws { try data.write(to: url, options: .atomic) }

    func rename(_ url: URL, to name: String) throws -> URL {
        let target = freeURL(for: name, excluding: url)
        guard target.standardizedFileURL != url.standardizedFileURL else { return url }
        try FileManager.default.moveItem(at: url, to: target)
        moveThumbnail(from: url, to: target, copy: false)
        return target
    }

    func duplicate(_ url: URL) throws -> URL {
        let name = url.deletingPathExtension().lastPathComponent
        let target = freeURL(for: "\(name) copy")
        try FileManager.default.copyItem(at: url, to: target)
        moveThumbnail(from: url, to: target, copy: true)
        return target
    }

    func delete(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: thumbnailURL(for: url))
    }

    // MARK: - Thumbnails

    func thumbnailURL(for project: URL) -> URL {
        thumbnailsFolder.appendingPathComponent(project.lastPathComponent).appendingPathExtension("png")
    }

    func thumbnail(for project: URL) -> UIImage? {
        UIImage(contentsOfFile: thumbnailURL(for: project).path)
    }

    func saveThumbnail(_ image: UIImage, for project: URL) {
        guard let data = image.pngData() else { return }
        try? data.write(to: thumbnailURL(for: project), options: .atomic)
    }

    private func moveThumbnail(from: URL, to: URL, copy: Bool) {
        let fm = FileManager.default
        let source = thumbnailURL(for: from), target = thumbnailURL(for: to)
        guard fm.fileExists(atPath: source.path) else { return }
        try? fm.removeItem(at: target)
        if copy { try? fm.copyItem(at: source, to: target) } else { try? fm.moveItem(at: source, to: target) }
    }

    // MARK: - Exports

    /// Where an export of `project` goes: Exports/<project name>.<ext> --
    /// the newest export of a project replaces the last one of that type.
    func exportURL(for projectName: String, fileExtension ext: String) -> URL {
        exportsFolder.appendingPathComponent(Self.cleanName(projectName)).appendingPathExtension(ext)
    }
}
