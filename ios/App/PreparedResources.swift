import Foundation

enum PreparedResources {
    static let requiredFiles = ["horizon-resources.json", "registries.json"]
    private static let damagedReportMarker = "horizon-report-damaged"

    static var destination: URL {
        URL.documentsDirectory.appending(path: "resources", directoryHint: .isDirectory)
    }

    static var isInstalled: Bool {
        isPrepared(at: destination)
    }

    /// Mirror the current launcher's startup gate: a valid manifest, a whole registry
    /// report, no empty top-level JSON tables, and a command report if its damage marker exists.
    /// The game remains authoritative for output-version and full schema validation.
    private static func isPrepared(at folder: URL) -> Bool {
        let manager = FileManager.default
        guard let manifest = try? Data(contentsOf: folder.appending(path: "horizon-resources.json")),
              (try? JSONSerialization.jsonObject(with: manifest)) != nil,
              isWholeJSON(folder.appending(path: "registries.json")) else {
            return false
        }
        if manager.fileExists(atPath: folder.appending(path: damagedReportMarker).path),
           !isWholeJSON(folder.appending(path: "commands.json")) {
            return false
        }
        guard let entries = try? manager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }
        return entries.allSatisfy { url in
            guard url.pathExtension == "json" else { return true }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  (values.fileSize ?? 0) > 0 else { return false }
            return isWholeJSON(url)
        }
    }

    private static func isWholeJSON(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let first = data.first(where: { ![9, 10, 13, 32].contains($0) }),
              let last = data.last(where: { ![9, 10, 13, 32].contains($0) }) else {
            return false
        }
        return first == UInt8(ascii: "{") && last == UInt8(ascii: "}")
    }

    /// Import an existing prepared Horizon resources directory transactionally.
    static func install(from source: URL) throws {
        let manager = FileManager.default
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }

        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: source.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AuthError("Choose a prepared Horizon resources folder.")
        }
        try rejectSymbolicLinks(in: source)
        guard isPrepared(at: source) else {
            throw AuthError("This folder is not a complete prepared Horizon resources folder for the current game.")
        }

        let documents = URL.documentsDirectory
        let staging = documents.appending(path: ".resources-importing", directoryHint: .isDirectory)
        let backup = documents.appending(path: ".resources-previous", directoryHint: .isDirectory)
        let target = destination

        // Recover a previous interrupted swap before starting another import.
        if manager.fileExists(atPath: backup.path) {
            if manager.fileExists(atPath: target.path) {
                try manager.removeItem(at: backup)
            } else {
                try manager.moveItem(at: backup, to: target)
            }
        }
        try? manager.removeItem(at: staging)
        defer { try? manager.removeItem(at: staging) }

        try manager.copyItem(at: source, to: staging)
        guard isPrepared(at: staging) else {
            throw AuthError("The resources folder changed or could not be copied completely.")
        }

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
