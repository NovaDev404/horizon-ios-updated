import Darwin
import Foundation

/// Creates the one-use account session file understood by Horizon 26.4's --session-file.
/// Access tokens never appear in argv, diagnostics or app preferences.
enum LaunchSession {
    private struct Payload: Encodable {
        let name: String
        let uuid: String
        let access_token: String
        let user_type = "msa"
        let xuid: String?
    }

    static func write(account: Account, accessToken: String, xuid: String?) throws -> URL {
        let uuid = account.id.replacingOccurrences(of: "-", with: "").lowercased()
        let validUUID = uuid.utf8.count == 32 && uuid.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
        guard validUUID, !account.name.isEmpty, !accessToken.isEmpty else {
            throw AuthError("The selected Minecraft account is incomplete. Sign in again.")
        }

        let folder = URL.applicationSupportDirectory
            .appending(path: "Horizon/sessions", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        removeExpiredFiles(in: folder)

        let payload = Payload(name: account.name, uuid: uuid, access_token: accessToken, xuid: xuid)
        let data = try JSONEncoder().encode(payload)
        let url = folder.appending(path: "session-\(UUID().uuidString).json")
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else {
            throw AuthError("Horizon couldn't create a private sign-in session.")
        }

        do {
            try data.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else {
                    throw AuthError("Horizon couldn't prepare the sign-in session.")
                }
                var written = 0
                while written < buffer.count {
                    let count = Darwin.write(descriptor, base.advanced(by: written), buffer.count - written)
                    if count < 0 {
                        if errno == EINTR { continue }
                        throw AuthError("Horizon couldn't save the private sign-in session.")
                    }
                    guard count > 0 else {
                        throw AuthError("Horizon couldn't save the private sign-in session.")
                    }
                    written += count
                }
            }
            guard fsync(descriptor) == 0 else {
                throw AuthError("Horizon couldn't finish saving the private sign-in session.")
            }
            close(descriptor)
            return url
        } catch {
            close(descriptor)
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    static func remove(_ url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func removeExpiredFiles(in folder: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let expiry = Date().addingTimeInterval(-120)
        for file in files where file.lastPathComponent.hasPrefix("session-") {
            let attributes = try? file.resourceValues(forKeys: [.contentModificationDateKey])
            let modified = attributes?.contentModificationDate ?? Date.distantPast
            if modified < expiry { try? FileManager.default.removeItem(at: file) }
        }
    }
}
