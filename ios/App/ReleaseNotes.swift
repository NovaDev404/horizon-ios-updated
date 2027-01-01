import Foundation
import SwiftUI

struct HorizonRelease: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    let version: String
    let build: String
    let url: URL
    let notes: String
    let published: Date?

    var key: [Int] {
        let parts = version.split(separator: ".").map { Int($0) ?? 0 }
        return parts + Array(repeating: 0, count: max(0, 3 - parts.count))
            + build.split(separator: ".").map { Int($0) ?? 0 }
    }
}

private struct GitHubReleaseRecord: Decodable {
    let id: Int
    let name: String?
    let htmlUrl: URL
    let body: String?
    let publishedAt: Date?
    let draft: Bool
    let prerelease: Bool
}

@MainActor
final class ReleaseStore: ObservableObject {
    @Published private(set) var releases: [HorizonRelease] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published private(set) var updateAvailable: HorizonRelease?
    private var lastCheck: Date?

    private static let endpoint = URL(string: "https://api.github.com/repos/NovaDev404/horizon-ios-updated/releases?per_page=20")!
    private static let pattern = try! NSRegularExpression(
        pattern: #"(\d+(?:\.\d+)+)\D+build\s*(\d+(?:\.\d+)?)"#,
        options: .caseInsensitive
    )

    var current: (version: String, build: String) {
        let info = Bundle.main.infoDictionary
        return (
            info?["CFBundleShortVersionString"] as? String ?? "0",
            info?["CFBundleVersion"] as? String ?? "0"
        )
    }

    func isCurrent(_ release: HorizonRelease) -> Bool {
        release.key == Self.key(current.version, current.build)
    }

    func isNewer(_ release: HorizonRelease) -> Bool {
        Self.key(current.version, current.build).lexicographicallyPrecedes(release.key)
    }

    func reload() async { lastCheck = nil; await check() }

    func check() async {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 3600 { return }
        lastCheck = Date()
        loading = true
        defer { loading = false }

        var request = URLRequest(url: Self.endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("horizon-launcher-ios", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else {
            failed = releases.isEmpty
            return
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: value) ?? .distantPast
        }
        guard let records = try? decoder.decode([GitHubReleaseRecord].self, from: data) else {
            failed = releases.isEmpty
            return
        }

        releases = records
            .filter { !$0.draft && !$0.prerelease }
            .compactMap(Self.parse)
            .sorted { $1.key.lexicographicallyPrecedes($0.key) }
        failed = false
        updateAvailable = releases.first(where: isNewer)
    }

    private static func key(_ version: String, _ build: String) -> [Int] {
        let parts = version.split(separator: ".").map { Int($0) ?? 0 }
        return parts + Array(repeating: 0, count: max(0, 3 - parts.count))
            + build.split(separator: ".").map { Int($0) ?? 0 }
    }

    private static func parse(_ release: GitHubReleaseRecord) -> HorizonRelease? {
        guard let name = release.name,
              let match = pattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let versionRange = Range(match.range(at: 1), in: name),
              let buildRange = Range(match.range(at: 2), in: name) else {
            return nil
        }
        return HorizonRelease(
            id: release.id, name: name,
            version: String(name[versionRange]), build: String(name[buildRange]),
            url: release.htmlUrl, notes: release.body ?? "", published: release.publishedAt
        )
    }
}

struct ReleaseNotesPanel: View {
    @StateObject private var store = ReleaseStore()

    var body: some View {
        NavigationStack {
            List {
                if let update = store.updateAvailable {
                    Section("Update available") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Horizon \(update.version) · build \(update.build)")
                                .font(.headline).monospacedDigit()
                            ReleaseMarkdown(notes: update.notes)
                            Link("Get this build on GitHub", destination: update.url)
                        }
                    }
                }

                if store.releases.isEmpty {
                    Section {
                        if store.loading {
                            ProgressView("Checking releases…")
                        } else if store.failed {
                            ContentUnavailableView(
                                "Couldn't load releases",
                                systemImage: "wifi.exclamationmark",
                                description: Text("Check your connection and try again.")
                            )
                            Button("Try again") { Task { await store.reload() } }
                        } else {
                            ContentUnavailableView(
                                "No app releases yet",
                                systemImage: "shippingbox",
                                description: Text("Published iOS builds will appear here.")
                            )
                        }
                    }
                }

                ForEach(store.releases) { release in
                    Section {
                        ReleaseMarkdown(notes: release.notes)
                        Link("Open release on GitHub", destination: release.url)
                    } header: {
                        HStack {
                            Text("\(release.version) · build \(release.build)")
                                .monospacedDigit()
                            Spacer()
                            if store.isCurrent(release) {
                                Text("Installed").foregroundStyle(.secondary)
                            } else if store.isNewer(release) {
                                Text("New").foregroundStyle(.cyan)
                            }
                            if let published = release.published {
                                Text(published, format: .dateTime.month(.abbreviated).day())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Release Notes")
            .refreshable { await store.reload() }
            .task { await store.check() }
        }
    }
}

private struct ReleaseMarkdown: View {
    let notes: String

    private var paragraphs: [AttributedString] {
        notes.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { line in
                let raw = line.hasPrefix("- ") || line.hasPrefix("* ")
                    ? String(line.dropFirst(2))
                    : line.replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces)
                return (try? AttributedString(markdown: raw)) ?? AttributedString(raw)
            }
    }

    var body: some View {
        if paragraphs.isEmpty {
            Text("No notes for this build").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
