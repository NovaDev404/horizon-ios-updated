import Foundation

enum PreparedResources {
    static let requiredFiles = [
        "horizon-resources.json",
        "facts.json",
        "block-tags.json",
        "block-behaviours.json",
        "gameplay-facts.json",
        "items.json"
    ]

    static var destination: URL {
        URL.documentsDirectory.appending(path: "resources", directoryHint: .isDirectory)
    }

    static var isInstalled: Bool {
        let manager = FileManager.default
        return requiredFiles.allSatisfy {
            manager.fileExists(atPath: destination.appending(path: $0).path)
        }
    }

    /// Import an existing prepared Horizon resources directory transactionally.
    /// The engine remains responsible for validating its exact output version and data.
    static func install(from source: URL) throws {
        let manager = FileManager.default
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }

        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: source.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AuthError("Choose a prepared Horizon resources folder.")
        }
        let missing = requiredFiles.filter {
            !manager.fileExists(atPath: source.appending(path: $0).path)
        }
        guard missing.isEmpty else {
            throw AuthError("This folder is missing \(missing[0]). Choose the prepared resources folder, not the game installation folder.")
        }
        try rejectSymbolicLinks(in: source)

        let documents = URL.documentsDirectory
        let staging = documents.appending(path: ".resources-importing", directoryHint: .isDirectory)
        let backup = documents.appending(path: ".resources-previous", directoryHint: .isDirectory)
        try? manager.removeItem(at: staging)
        try? manager.removeItem(at: backup)
        defer { try? manager.removeItem(at: staging) }

        try manager.copyItem(at: source, to: staging)
        let stillComplete = requiredFiles.allSatisfy {
            manager.fileExists(atPath: staging.appending(path: $0).path)
        }
        guard stillComplete else {
            throw AuthError("The resources folder could not be copied completely.")
        }

        let target = destination
        if manager.fileExists(atPath: target.path) {
            try manager.moveItem(at: target, to: backup)
        }
        do {
            try manager.moveItem(at: staging, to: target)
            try? manager.removeItem(at: backup)
        } catch {
            if manager.fileExists(atPath: backup.path) && !manager.fileExists(atPath: target.path) {
                try? manager.moveItem(at: backup, to: target)
            }
            throw AuthError("Horizon couldn't replace its resources folder. The previous copy has been kept.")
        }
    }

    private static func rejectSymbolicLinks(in root: URL) throws {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            throw AuthError("Horizon couldn't inspect the selected resources folder.")
        }
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                throw AuthError("The selected resources folder contains a symbolic link. Choose a normal prepared folder.")
            }
        }
    }
}
