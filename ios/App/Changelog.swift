import Foundation
import SwiftUI

struct HorizonChange: Identifiable, Equatable {
    let id: String
    let title: String
    let body: String
    let date: Date
    let url: URL?
}

@MainActor
final class ChangelogStore: ObservableObject {
    @Published private(set) var changes: [HorizonChange] = []
    @Published private(set) var loading = false
    @Published private(set) var errorMessage: String?

    private static let repository = "NovaDev404/horizon-ios-updated"
    private static let endpoint = URL(string: "https://api.github.com/repos/\(repository)/commits?sha=main&per_page=40")!
    private let cacheURL: URL
    private var generation = UUID()

    init() {
        cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("horizon-changelog.json")
        if let data = try? Data(contentsOf: cacheURL) {
            changes = Self.parse(data) ?? []
        }
    }

    func reload() async {
        let current = UUID()
        generation = current
        loading = true
        defer { if generation == current { loading = false } }

        var request = URLRequest(url: Self.endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("horizon-launcher-ios", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard generation == current, !Task.isCancelled else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                errorMessage = status == 403 || status == 429
                    ? "GitHub's unauthenticated request limit was reached. Showing cached changes."
                    : "GitHub returned an error (\(status)). Showing cached changes."
                return
            }
            guard let parsed = Self.parse(data) else {
                errorMessage = "GitHub returned an unreadable changelog."
                return
            }
            changes = parsed
            errorMessage = nil
            try? data.write(to: cacheURL, options: .atomic)
        } catch {
            guard generation == current, !Task.isCancelled else { return }
            errorMessage = changes.isEmpty ? error.localizedDescription : "Offline. Showing cached changes."
        }
    }

    private static func parse(_ data: Data) -> [HorizonChange]? {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        var recognized = list.isEmpty
        var seen = Set<String>()

        let parsed = list.compactMap { item -> HorizonChange? in
            guard let sha = item["sha"] as? String, !sha.isEmpty,
                  let commit = item["commit"] as? [String: Any],
                  let message = commit["message"] as? String else { return nil }
            recognized = true
            let lines = message.components(separatedBy: .newlines)
            let title = (lines.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !title.hasPrefix("Merge "), seen.insert(sha).inserted else { return nil }

            let rawBody = lines.dropFirst()
                .filter {
                    !$0.lowercased().hasPrefix("co-authored-by:") &&
                    !$0.hasPrefix("Signed-off-by:")
                }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let body = rawBody.components(separatedBy: "\n\n")
                .map { $0.replacingOccurrences(of: "\n", with: " ") }
                .joined(separator: "\n\n")
            let committer = commit["committer"] as? [String: Any]
            let date = (committer?["date"] as? String).flatMap(formatter.date(from:)) ?? .distantPast
            let url = (item["html_url"] as? String).flatMap(URL.init(string:))
            return HorizonChange(id: sha, title: title, body: body, date: date, url: url)
        }
        return recognized ? parsed : nil
    }
}

struct NewsPanel: View {
    @StateObject private var store = ChangelogStore()
    @State private var expanded = Set<String>()

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage = store.errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if store.loading && store.changes.isEmpty {
                    Section { ProgressView("Loading changes…") }
                } else if store.changes.isEmpty {
                    ContentUnavailableView(
                        "No changes to show",
                        systemImage: "sparkles",
                        description: Text("The latest changes from the Horizon repository will appear here.")
                    )
                }

                ForEach(store.changes) { change in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            if expanded.contains(change.id) {
                                expanded.remove(change.id)
                            } else {
                                expanded.insert(change.id)
                            }
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: "circle.fill")
                                    .font(.system(size: 5))
                                    .foregroundStyle(.cyan)
                                Text(change.title)
                                    .font(.body.weight(.semibold))
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .rotationEffect(.degrees(expanded.contains(change.id) ? 180 : 0))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Text(change.date, style: .date)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if expanded.contains(change.id), !change.body.isEmpty {
                            Text(change.body)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if expanded.contains(change.id), let url = change.url {
                            Link("View commit on GitHub", destination: url)
                                .font(.caption)
                        }
                    }
                    .padding(.vertical, 5)
                }

                Section {
                    Link(
                        "All commits on GitHub",
                        destination: URL(string: "https://github.com/\(Self.repository)/commits/main")!
                    )
                }
            }
            .navigationTitle("What's New")
            .refreshable { await store.reload() }
            .task { if store.changes.isEmpty { await store.reload() } }
        }
    }

    private static let repository = "NovaDev404/horizon-ios-updated"
}
