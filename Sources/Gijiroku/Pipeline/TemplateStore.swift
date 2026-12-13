import AppKit
import Foundation

/// Minutes templates as Markdown files the user can edit or add to.
/// Each file's body is inserted into the prompt as "本文の構成".
@MainActor
final class TemplateStore: ObservableObject {
    static let autoName = MinutesTemplate.auto.label

    @Published private(set) var names: [String] = []

    var folder: URL { AppPaths.support.appendingPathComponent("Templates", isDirectory: true) }

    init() {
        installDefaults()
        reload()
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let found = files.filter { $0.pathExtension.lowercased() == "md" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
        // The built-in order first, then the user's own templates.
        let builtIn = MinutesTemplate.allCases.map(\.label).filter(found.contains)
        names = builtIn + found.filter { !builtIn.contains($0) }
    }

    func structure(named name: String) -> String {
        let url = folder.appendingPathComponent(name + ".md")
        if let text = try? String(contentsOf: url, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        return MinutesTemplate.allCases.first { $0.label == name }?.structure ?? MinutesTemplate.auto.structure
    }

    func openFolder() {
        installDefaults()
        NSWorkspace.shared.open(folder)
    }

    /// Write the built-in templates that are missing (an edited file is never overwritten).
    private func installDefaults() {
        try? AppPaths.ensure(folder)
        for template in MinutesTemplate.allCases {
            let url = folder.appendingPathComponent(template.label + ".md")
            if !FileManager.default.fileExists(atPath: url.path) {
                try? template.structure.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }
}
