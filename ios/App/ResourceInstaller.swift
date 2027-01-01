import CommonCrypto
import CryptoKit
import Foundation

@_silgen_name("horizon_ios_assemble_resources")
private func horizon_ios_assemble_resources(
    _ facts: UnsafePointer<CChar>,
    _ clientJar: UnsafePointer<CChar>,
    _ assetIndex: UnsafePointer<CChar>,
    _ assetsDir: UnsafePointer<CChar>,
    _ output: UnsafePointer<CChar>,
    _ errorOutput: UnsafeMutablePointer<CChar>?,
    _ errorCapacity: Int
) -> Int32

enum ResourceInstaller {
    enum InstallError: LocalizedError {
        case message(String)

        var errorDescription: String? {
            switch self {
            case .message(let text): return text
            }
        }
    }

    private struct Asset: Sendable {
        let hash: String
        let size: Int64
    }

    private struct HostedManifest {
        let archiveURL: URL
        let archiveSHA256: String
        let archiveSize: Int64
        let clientSHA1: String
        let clientSize: Int64
        let assetIndexID: String
        let assetIndexSHA1: String
        let assetIndexSize: Int64
    }

    private static var minecraftVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "HorizonMinecraftVersion") as? String ?? "26.4.1"
    }

    private static var hostedBaseURL: String {
        "https://sideloading.net/downloads/horizon/\(minecraftVersion)"
    }

    private static var factsManifestURL: URL {
        URL(string: "\(hostedBaseURL)/manifest.json")!
    }

    private static var factsArchiveURL: URL {
        URL(string: "\(hostedBaseURL)/horizon-facts-\(minecraftVersion).zip")!
    }

    private static let masterVersionManifestURL =
        URL(string: "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json")!

    private static let expectedFactsSchema = 1
    private static let expectedHorizonOutputVersion = 6
    private static let rangeChunkSize: Int64 = 4 * 1024 * 1024
    private static let assetBatchSize = 12

    @MainActor
    static func install(progress: @escaping @MainActor (String, Double) -> Void) async throws {
        let version = minecraftVersion
        guard isSafePathComponent(version) else {
            throw InstallError.message("The app has an invalid Minecraft version setting.")
        }

        let fileManager = FileManager.default
        let cacheRoot = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "Horizon/Minecraft/\(version)", directoryHint: .isDirectory)
        let factsDirectory = cacheRoot.appending(path: "facts", directoryHint: .isDirectory)
        let versionDirectory = cacheRoot.appending(path: "versions/\(version)", directoryHint: .isDirectory)
        let assetsDirectory = cacheRoot.appending(path: "assets", directoryHint: .isDirectory)
        let indexesDirectory = assetsDirectory.appending(path: "indexes", directoryHint: .isDirectory)
        let objectsDirectory = assetsDirectory.appending(path: "objects", directoryHint: .isDirectory)
        for directory in [factsDirectory, versionDirectory, indexesDirectory, objectsDirectory] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        progress("Checking Horizon's \(version) manifest…", 0.02)
        let manifestData = try await fetchData(
            from: factsManifestURL,
            allowedHosts: ["sideloading.net"]
        )
        let hosted = try parseHostedManifest(manifestData, version: version)

        let factsArchive = factsDirectory.appending(path: "horizon-facts-\(version).zip")
        progress("Downloading Horizon's prepared tables…", 0.05)
        try await download(
            hosted.archiveURL,
            to: factsArchive,
            allowedHosts: ["sideloading.net"],
            expectedSize: hosted.archiveSize,
            expectedSHA256: hosted.archiveSHA256
        )

        progress("Fetching Mojang's official version manifest…", 0.10)
        let masterData = try await fetchData(
            from: masterVersionManifestURL,
            allowedHosts: ["piston-meta.mojang.com"]
        )
        let master = try jsonObject(masterData, label: "Mojang version manifest")
        guard let versions = master["versions"] as? [[String: Any]],
              let selected = versions.first(where: { $0["id"] as? String == version }),
              let metadataURLText = selected["url"] as? String,
              let metadataSHA1 = selected["sha1"] as? String,
              isSHA1(metadataSHA1) else {
            throw InstallError.message("Mojang's official manifest does not contain Minecraft \(version).")
        }

        let metadataURL = try checkedURL(
            metadataURLText,
            allowedHosts: ["piston-meta.mojang.com", "launchermeta.mojang.com"]
        )
        let metadataData = try await fetchData(
            from: metadataURL,
            allowedHosts: ["piston-meta.mojang.com", "launchermeta.mojang.com"]
        )
        guard sha1(metadataData) == metadataSHA1.lowercased() else {
            throw InstallError.message("Mojang's \(version) version metadata failed SHA-1 verification.")
        }
        let metadata = try jsonObject(metadataData, label: "Minecraft \(version) version metadata")
        guard metadata["id"] as? String == version else {
            throw InstallError.message("Mojang returned metadata for a different Minecraft version.")
        }
        try metadataData.write(
            to: versionDirectory.appending(path: "\(version).json"),
            options: .atomic
        )

        guard let downloads = metadata["downloads"] as? [String: Any],
              let client = downloads["client"] as? [String: Any],
              let clientURLText = client["url"] as? String,
              let clientSHA1 = client["sha1"] as? String,
              isSHA1(clientSHA1),
              let clientSize = integer(client["size"]),
              clientSize > 0 else {
            throw InstallError.message("Mojang's version metadata is missing its client JAR download.")
        }
        guard clientSHA1.lowercased() == hosted.clientSHA1,
              clientSize == hosted.clientSize else {
            throw InstallError.message("The official client JAR differs from the hash and size in Horizon's manifest.")
        }

        let clientURL = try checkedURL(
            clientURLText,
            allowedHosts: ["piston-data.mojang.com", "launcher.mojang.com"]
        )
        let clientJar = versionDirectory.appending(path: "\(version).jar")
        progress("Downloading and verifying Minecraft \(version)…", 0.16)
        try await download(
            clientURL,
            to: clientJar,
            allowedHosts: ["piston-data.mojang.com", "launcher.mojang.com"],
            expectedSize: clientSize,
            expectedSHA1: clientSHA1
        )

        guard let assetIndexInfo = metadata["assetIndex"] as? [String: Any],
              let assetIndexID = assetIndexInfo["id"] as? String,
              isSafePathComponent(assetIndexID),
              let assetIndexURLText = assetIndexInfo["url"] as? String,
              let assetIndexSHA1 = assetIndexInfo["sha1"] as? String,
              isSHA1(assetIndexSHA1),
              let assetIndexSize = integer(assetIndexInfo["size"]),
              assetIndexSize > 0 else {
            throw InstallError.message("Mojang's version metadata is missing its asset index.")
        }
        guard assetIndexID == hosted.assetIndexID,
              assetIndexSHA1.lowercased() == hosted.assetIndexSHA1,
              assetIndexSize == hosted.assetIndexSize else {
            throw InstallError.message("The official asset index differs from Horizon's pinned id, hash or size.")
        }

        let assetIndexURL = try checkedURL(
            assetIndexURLText,
            allowedHosts: ["piston-meta.mojang.com", "launchermeta.mojang.com"]
        )
        let assetIndex = indexesDirectory.appending(path: "\(assetIndexID).json")
        progress("Downloading Minecraft's asset index…", 0.22)
        try await download(
            assetIndexURL,
            to: assetIndex,
            allowedHosts: ["piston-meta.mojang.com", "launchermeta.mojang.com"],
            expectedSize: assetIndexSize,
            expectedSHA1: assetIndexSHA1
        )

        let assets = try parseAssets(from: Data(contentsOf: assetIndex))
        guard !assets.isEmpty else {
            throw InstallError.message("Mojang's asset index contains no files.")
        }

        progress("Checking \(assets.count) official assets…", 0.25)
        var completed = 0
        for start in stride(from: 0, to: assets.count, by: assetBatchSize) {
            let batch = Array(assets[start..<min(start + assetBatchSize, assets.count)])
            try await withThrowingTaskGroup(of: Void.self) { group in
                for asset in batch {
                    group.addTask {
                        let prefix = String(asset.hash.prefix(2))
                        let folder = objectsDirectory.appending(
                            path: prefix,
                            directoryHint: .isDirectory
                        )
                        let destination = folder.appending(path: asset.hash)
                        let url = URL(
                            string: "https://resources.download.minecraft.net/\(prefix)/\(asset.hash)"
                        )!
                        try await download(
                            url,
                            to: destination,
                            allowedHosts: ["resources.download.minecraft.net"],
                            expectedSize: asset.size,
                            expectedSHA1: asset.hash
                        )
                    }
                }
                try await group.waitForAll()
            }
            completed += batch.count
            let fraction = 0.25 + 0.60 * Double(completed) / Double(assets.count)
            progress("Downloading Minecraft assets (\(completed) of \(assets.count))…", fraction)
        }

        let assembledResources = cacheRoot.appending(
            path: ".resources-assembling-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try? fileManager.removeItem(at: assembledResources)
        defer { try? fileManager.removeItem(at: assembledResources) }

        progress("Assembling Horizon's resources and sounds…", 0.89)
        let assemblyResult = await Task.detached(priority: .utility) {
            var errorBuffer = [CChar](repeating: 0, count: 2048)
            let status = factsArchive.path.withCString { factsPath in
                clientJar.path.withCString { jarPath in
                    assetIndex.path.withCString { indexPath in
                        assetsDirectory.path.withCString { storePath in
                            assembledResources.path.withCString { outputPath in
                                errorBuffer.withUnsafeMutableBufferPointer { errorPointer in
                                    horizon_ios_assemble_resources(
                                        factsPath,
                                        jarPath,
                                        indexPath,
                                        storePath,
                                        outputPath,
                                        errorPointer.baseAddress,
                                        errorPointer.count
                                    )
                                }
                            }
                        }
                    }
                }
            }
            let error = errorBuffer.withUnsafeBufferPointer { buffer -> String in
                guard let pointer = buffer.baseAddress, pointer.pointee != 0 else { return "" }
                return String(cString: pointer)
            }
            return (status, error)
        }.value

        guard assemblyResult.0 == 0 else {
            throw InstallError.message(
                assemblyResult.1.isEmpty
                    ? "Horizon could not assemble the verified Minecraft files."
                    : "Horizon preparation failed: \(assemblyResult.1)"
            )
        }

        progress("Validating and installing the prepared resources…", 0.97)
        try await Task.detached(priority: .utility) {
            try PreparedResources.install(from: assembledResources)
        }.value
        progress("Minecraft \(version) is ready to play.", 1.0)
    }

    private static func parseHostedManifest(_ data: Data, version: String) throws -> HostedManifest {
        let root = try jsonObject(data, label: "Horizon download manifest")
        guard root["minecraft"] as? String == version,
              integer(root["horizon_output_version"]) == 6,
              integer(root["facts_schema"]) == 1,
              let archive = root["archive"] as? [String: Any],
              let archiveURLText = archive["url"] as? String,
              let archiveSHA256 = archive["sha256"] as? String,
              isSHA256(archiveSHA256),
              let archiveSize = integer(archive["size_bytes"]),
              archiveSize > 0,
              let clientJar = root["client_jar"] as? [String: Any],
              let clientSHA1 = clientJar["sha1"] as? String,
              isSHA1(clientSHA1),
              let clientSize = integer(clientJar["size_bytes"]),
              clientSize > 0,
              let assetIndex = root["asset_index"] as? [String: Any],
              let assetIndexID = assetIndex["id"] as? String,
              isSafePathComponent(assetIndexID),
              let assetIndexSHA1 = assetIndex["sha1"] as? String,
              isSHA1(assetIndexSHA1),
              let assetIndexSize = integer(assetIndex["size_bytes"]),
              assetIndexSize > 0 else {
            throw InstallError.message("Horizon manifest.json is missing a required version, schema, size or checksum field.")
        }

        let archiveURL = try checkedURL(archiveURLText, allowedHosts: ["sideloading.net"])
        guard archiveURL == factsArchiveURL else {
            throw InstallError.message("Horizon manifest.json points to an unexpected facts archive URL.")
        }

        return HostedManifest(
            archiveURL: archiveURL,
            archiveSHA256: archiveSHA256.lowercased(),
            archiveSize: archiveSize,
            clientSHA1: clientSHA1.lowercased(),
            clientSize: clientSize,
            assetIndexID: assetIndexID,
            assetIndexSHA1: assetIndexSHA1.lowercased(),
            assetIndexSize: assetIndexSize
        )
    }

    private static func integer(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber else { return nil }
        return number.int64Value
    }

    private static func isSafePathComponent(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { byte in
            (byte >= 48 && byte <= 57)
                || (byte >= 65 && byte <= 90)
                || (byte >= 97 && byte <= 122)
                || byte == 45 || byte == 46 || byte == 95
        }
    }

    private static func parseAssets(from data: Data) throws -> [Asset] {
        let root = try jsonObject(data, label: "Minecraft asset index")
        guard let objects = root["objects"] as? [String: Any] else {
            throw InstallError.message("Mojang's asset index has no objects dictionary.")
        }

        var byHash: [String: Int64] = [:]
        for (name, rawValue) in objects {
            guard let info = rawValue as? [String: Any],
                  let rawHash = info["hash"] as? String,
                  isSHA1(rawHash),
                  let size = integer(info["size"]),
                  size >= 0 else {
                throw InstallError.message("Mojang's asset index has an invalid entry for \(name).")
            }
            let hash = rawHash.lowercased()
            if let existing = byHash[hash], existing != size {
                throw InstallError.message("Mojang's asset index assigns two sizes to the same hash.")
            }
            byHash[hash] = size
        }
        return byHash.map { Asset(hash: $0.key, size: $0.value) }
            .sorted { $0.hash < $1.hash }
    }

    private static func jsonObject(_ data: Data, label: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InstallError.message("\(label) was not a JSON object.")
        }
        return object
    }

    private static func isSHA1(_ value: String) -> Bool {
        value.count == 40 && value.allSatisfy { $0.isHexDigit }
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit }
    }

    private static func checkedURL(_ text: String, allowedHosts: Set<String>) throws -> URL {
        guard let url = URL(string: text),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              allowedHosts.contains(host),
              url.user == nil,
              url.password == nil else {
            throw InstallError.message("Refusing an unexpected HTTPS download URL from metadata.")
        }
        return url
    }

    private static func validateResponse(_ response: URLResponse, allowedHosts: Set<String>) throws {
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let finalURL = http.url,
              finalURL.scheme?.lowercased() == "https",
              let host = finalURL.host?.lowercased(),
              allowedHosts.contains(host) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw InstallError.message("A download failed its HTTPS/host check (HTTP status \(status)).")
        }
    }

    private static func fetchData(from url: URL, allowedHosts: Set<String>) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        try validateResponse(response, allowedHosts: allowedHosts)
        guard data.count <= 16 * 1024 * 1024 else {
            throw InstallError.message("A metadata response was unexpectedly large.")
        }
        return data
    }

    /// Saves each complete Range response to a persistent .partial file. The next attempt
    /// resumes from the last complete chunk if the app is interrupted or the network drops.
    private static func download(
        _ url: URL,
        to destination: URL,
        allowedHosts: Set<String>,
        expectedSize: Int64,
        expectedSHA1: String? = nil,
        expectedSHA256: String? = nil
    ) async throws {
        guard expectedSize >= 0 else {
            throw InstallError.message("A download advertised an invalid file size.")
        }

        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path),
           let values = try? destination.resourceValues(forKeys: [.fileSizeKey]),
           Int64(values.fileSize ?? -1) == expectedSize,
           (expectedSHA1 == nil || (try? sha1File(destination)) == expectedSHA1?.lowercased()),
           (expectedSHA256 == nil || (try? sha256File(destination)) == expectedSHA256?.lowercased()) {
            return
        }

        let partial = destination.appendingPathExtension("partial")
        var offset: Int64 = 0
        if let attributes = try? manager.attributesOfItem(atPath: partial.path),
           let size = (attributes[.size] as? NSNumber)?.int64Value {
            offset = size
        }
        if offset < 0 || offset > expectedSize {
            try? manager.removeItem(at: partial)
            offset = 0
        }

        try manager.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        if expectedSize == 0 {
            try Data().write(to: partial, options: .atomic)
        }

        while offset < expectedSize {
            let end = min(offset + rangeChunkSize - 1, expectedSize - 1)
            var request = URLRequest(url: url)
            request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
            let (data, response) = try await URLSession.shared.data(for: request)
            try validateResponse(response, allowedHosts: allowedHosts)
            guard let http = response as? HTTPURLResponse else {
                throw InstallError.message("A download returned a non-HTTP response.")
            }

            if http.statusCode == 206 {
                guard let header = http.value(forHTTPHeaderField: "Content-Range"),
                      let range = parseContentRange(header),
                      range.start == offset,
                      range.total == expectedSize,
                      range.end <= end,
                      Int64(data.count) == range.end - range.start + 1 else {
                    throw InstallError.message("A ranged download returned an invalid Content-Range header.")
                }

                if !manager.fileExists(atPath: partial.path) {
                    guard manager.createFile(atPath: partial.path, contents: nil) else {
                        throw InstallError.message("Horizon couldn't create a temporary download file.")
                    }
                }
                let handle = try FileHandle(forWritingTo: partial)
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
                try handle.close()
                offset += Int64(data.count)
            } else if http.statusCode == 200 {
                // An endpoint that ignores Range returned the complete object; replace
                // the partial rather than appending a duplicate copy.
                guard Int64(data.count) == expectedSize else {
                    throw InstallError.message("A server ignored the Range request but returned an incomplete file.")
                }
                try data.write(to: partial, options: .atomic)
                offset = expectedSize
            } else {
                throw InstallError.message("A download failed with HTTP status \(http.statusCode).")
            }
        }

        let validSHA1: Bool
        if let expectedSHA1 {
            validSHA1 = try sha1File(partial) == expectedSHA1.lowercased()
        } else {
            validSHA1 = true
        }
        let validSHA256: Bool
        if let expectedSHA256 {
            validSHA256 = try sha256File(partial) == expectedSHA256.lowercased()
        } else {
            validSHA256 = true
        }
        guard offset == expectedSize, validSHA1, validSHA256 else {
            try? manager.removeItem(at: partial)
            throw InstallError.message("Downloaded file failed its final size or checksum verification: \(destination.lastPathComponent).")
        }

        try? manager.removeItem(at: destination)
        try manager.moveItem(at: partial, to: destination)
    }

    private static func parseContentRange(_ value: String) -> (start: Int64, end: Int64, total: Int64)? {
        let sections = value.split(separator: " ", maxSplits: 1)
        guard sections.count == 2, sections[0].lowercased() == "bytes" else { return nil }
        let totalSections = sections[1].split(separator: "/", omittingEmptySubsequences: false)
        guard totalSections.count == 2,
              let total = Int64(totalSections[1]) else { return nil }
        let bounds = totalSections[0].split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2,
              let start = Int64(bounds[0]),
              let end = Int64(bounds[1]),
              start >= 0, end >= start, total > end else { return nil }
        return (start, end, total)
    }

    private static func sha1(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        data.withUnsafeBytes { bytes in
            _ = CC_SHA1(bytes.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func sha1File(_ url: URL) throws -> String {
        var context = CC_SHA1_CTX()
        CC_SHA1_Init(&context)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            data.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress {
                    _ = CC_SHA1_Update(&context, base, CC_LONG(bytes.count))
                }
            }
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        digest.withUnsafeMutableBufferPointer { buffer in
            _ = CC_SHA1_Final(buffer.baseAddress, &context)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func sha256File(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
