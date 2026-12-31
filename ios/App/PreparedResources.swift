import Foundation

enum PreparedResources {
    // Keep these in step with crates/horizon-prepare/src/facts.rs (OUTPUT_VERSION 6,
    // SCHEMA 7). The engine remains the final authority at startup.
    static let requiredFiles = [
        "horizon-resources.json",
        "horizon-prepare.json",
        "attributes.json",
        "block-behaviours.json",
        "cached-collision.nbt",
        "command-registries.json",
        "commands.json",
        "creative-inventory.json",
        "damage-catalog.json",
        "datafix-tables.json",
        "entity-models.json",
        "entity-types.json",
        "facts.json",
        "gameplay-facts.json",
        "items.json",
        "landing-definitions.json",
        "mob-data.json",
        "model-states.json",
        "movement-properties.nbt",
        "occlusion.nbt",
        "player-float-ids.json",
        "registries.json",
        "render-definitions.json",
        "worldgen/block_flags.json"
    ]
    private static let expectedSchema = 7
    private static let expectedOutputVersion = 6
    private static let damagedReportMarker = "horizon-report-damaged"

    private static var expectedMinecraftVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "HorizonMinecraftVersion") as? String ?? "26.4.1"
    }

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
        guard let manifestData = try? Data(contentsOf: folder.appending(path: "horizon-resources.json")),
              let manifest = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
              (manifest["schema"] as? NSNumber)?.intValue == expectedSchema,
              manifest["minecraft"] as? String == expectedMinecraftVersion,
              let stampData = try? Data(contentsOf: folder.appending(path: "horizon-prepare.json")),
              let stamp = try? JSONSerialization.jsonObject(with: stampData) as? [String: Any],
              (stamp["output_version"] as? NSNumber)?.intValue == expectedOutputVersion else {
            return false
        }
        guard requiredFiles.allSatisfy({ manager.fileExists(atPath: folder.appending(path: $0).path) }),
              isWholeJSON(folder.appending(path: "registries.json")) else {
            return false
        }
        let presets = folder.appending(path: "worldgen/presets.json")
        let biomeParameters = folder.appending(path: "worldgen/biome_parameters", directoryHint: .isDirectory)
        let hasBiomeParameters = (try? manager.contentsOfDirectory(atPath: biomeParameters.path).isEmpty) == false
        guard manager.fileExists(atPath: presets.path) || hasBiomeParameters else { return false }
        let requiredAssets = [
            "assets/minecraft/resourcepacks/programmer_art.zip",
            "assets/minecraft/resourcepacks/high_contrast.zip",
            "assets/minecraft/textures/gui/title/background/panorama_0.png",
            "assets/minecraft/textures/gui/title/background/panorama_1.png",
            "assets/minecraft/textures/gui/title/background/panorama_2.png",
            "assets/minecraft/textures/gui/title/background/panorama_3.png",
            "assets/minecraft/textures/gui/title/background/panorama_4.png",
            "assets/minecraft/textures/gui/title/background/panorama_5.png",
            "assets/minecraft/textures/gui/title/background/panorama_overlay.png",
            "assets/minecraft/font/unifont.zip",
            "assets/pack.mcmeta",
            "assets/minecraft/sounds.json"
        ]
        guard requiredAssets.allSatisfy({ manager.fileExists(atPath: folder.appending(path: $0).path) }) else {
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
            throw AuthError("This folder is not a complete Horizon 26.4.1 resources folder (schema 7, output version 6). Prepare it again with the matching Horizon release.")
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
