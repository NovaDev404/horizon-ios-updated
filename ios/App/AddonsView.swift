import SwiftUI

/// Kelly-Inc's Add-ons page structure, backed by the current 26.4.1 Modrinth client.
struct AddonsView: View {
    @EnvironmentObject private var store: AddonStore

    var body: some View {
        NavigationStack {
            List {
                Picker("Type", selection: $store.kind) {
                    ForEach(AddonKind.allCases) { Text($0.shortTitle).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                if store.kind == .mod {
                    Label(
                        "Horizon carries over a mod's blocks, items, recipes and textures. Java code doesn't run, so client-only performance mods such as Sodium won't work.",
                        systemImage: "info.circle"
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }

                Section {
                    ForEach(store.results) { hit in
                        NavigationLink(value: hit) {
                            AddonRow(hit: hit)
                        }
                        .task {
                            if hit.id == store.results.last?.id {
                                await store.loadMore()
                            }
                        }
                    }
                    if store.loadingMore {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } header: {
                    if store.phase == .loaded && !store.results.isEmpty {
                        Text("\(store.total.formatted()) for Minecraft \(ModrinthClient.gameVersion)")
                    }
                }
            }
            .overlay { overlay }
            .navigationTitle("Add-ons")
            .navigationDestination(for: ModrinthHit.self) {
                AddonDetailView(hit: $0, kind: store.kind)
            }
            .searchable(text: $store.query, prompt: "Search Modrinth")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { InstalledAddonsView() } label: {
                        Label("Installed", systemImage: "tray.full")
                    }
                }
            }
            .task(id: "\(store.kind.rawValue)|\(store.query)") {
                if !store.query.isEmpty {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                }
                guard !Task.isCancelled else { return }
                await store.search()
            }
            .refreshable { await store.search() }
        }
        .tint(KellyLauncherTheme.accent)
    }

    @ViewBuilder
    private var overlay: some View {
        switch store.phase {
        case .idle, .loading:
            if store.results.isEmpty { ProgressView() }
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't reach Modrinth", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await store.search() } }
            }
        case .loaded:
            if store.results.isEmpty {
                if store.query.isEmpty {
                    ContentUnavailableView("Nothing for \(ModrinthClient.gameVersion) yet",
                                           systemImage: "shippingbox")
                } else {
                    ContentUnavailableView("No add-ons match “\(store.query)”",
                                           systemImage: "magnifyingglass")
                }
            }
        }
    }
}

struct AddonIcon: View {
    let url: URL?
    var size: CGFloat = 48

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().interpolation(.none).scaledToFill()
        } placeholder: {
            Image(systemName: "shippingbox").foregroundStyle(.tertiary)
        }
        .frame(width: size, height: size)
        .background(Color(uiColor: .tertiarySystemFill))
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24))
    }
}

struct AddonRow: View {
    let hit: ModrinthHit

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AddonIcon(url: hit.icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.title).font(.headline).lineLimit(1)
                Text(hit.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                Label(hit.downloads.formatted(), systemImage: "arrow.down.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            AddonGetButton(hit: hit)
        }
        .padding(.vertical, 4)
    }
}

/// Get → progress ring while downloading → checkmark, as in the reference launcher.
struct AddonGetButton: View {
    @EnvironmentObject private var store: AddonStore
    let hit: ModrinthHit

    var body: some View {
        Group {
            if store.isInstalled(hit.id) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(KellyLauncherTheme.accent)
                    .accessibilityLabel("Installed")
            } else if let progress = store.progress[hit.id] {
                Button { store.cancel(hit.id) } label: {
                    AddonProgressRing(value: progress)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Cancels the download")
            } else if store.errors[hit.id] != nil {
                Button(action: { store.install(hit) }) {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityLabel("Retry \(hit.title)")
            } else {
                Button("Get") { store.install(hit) }
                    .buttonStyle(.bordered)
                    .tint(KellyLauncherTheme.accent)
                    .accessibilityLabel("Get \(hit.title)")
            }
        }
        .frame(minWidth: 44, minHeight: 44)
    }
}

private struct AddonProgressRing: View {
    let value: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.18), lineWidth: 3)
            Circle()
                .trim(from: 0, to: min(max(value, 0), 1))
                .stroke(KellyLauncherTheme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(width: 30, height: 30)
        .padding(7)
        .contentShape(Rectangle())
    }
}

struct AddonDetailView: View {
    @EnvironmentObject private var store: AddonStore
    let hit: ModrinthHit
    let kind: AddonKind

    @State private var project: AddonProject?
    @State private var loadError: String?

    private var pageURL: URL {
        URL(string: "https://modrinth.com/\(kind.pagePath)/\(hit.slug)")!
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    AddonIcon(url: hit.icon, size: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hit.title).font(.title2.bold())
                        Text("by \(hit.author)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 24) {
                    stat(hit.downloads.formatted(), "Downloads")
                    if let project {
                        stat(project.followers.formatted(), "Followers")
                        stat(project.updated.formatted(.relative(presentation: .named)), "Updated")
                    }
                }

                action

                if let error = store.errors[hit.id] {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                Text(hit.description).font(.body)

                if let project {
                    Text(Self.markdown(project.body))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else if let loadError {
                    Text(loadError).font(.footnote).foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(20)
        }
        .navigationTitle(hit.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: pageURL)
            }
        }
        .task {
            do { project = try await store.project(hit.id) }
            catch { loadError = error.localizedDescription }
        }
        .tint(KellyLauncherTheme.accent)
    }

    @ViewBuilder
    private var action: some View {
        if store.isInstalled(hit.id) {
            Label("Installed", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(KellyLauncherTheme.notice, in: RoundedRectangle(cornerRadius: 14))
        } else if let progress = store.progress[hit.id] {
            HStack(spacing: 12) {
                ProgressView(value: progress).tint(KellyLauncherTheme.accent)
                Button("Cancel") { store.cancel(hit.id) }
                    .buttonStyle(.bordered)
            }
            .frame(minHeight: 50)
        } else {
            Button(action: { store.install(hit) }) {
                Label("Get \(kind == .mod ? "Mod" : String(kind.title.dropLast(1)))",
                      systemImage: "arrow.down")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(KellyLauncherTheme.accent)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Modrinth descriptions can contain Markdown and HTML; keep the readable text.
    private static func markdown(_ body: String) -> AttributedString {
        let cleaned = body
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("![") }
            .joined(separator: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let capped = String(cleaned.prefix(4000))
        return (try? AttributedString(
            markdown: capped,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(capped)
    }
}

struct InstalledAddonsView: View {
    @EnvironmentObject private var store: AddonStore

    var body: some View {
        List {
            ForEach(AddonKind.allCases) { kind in
                let items = store.installed.filter { $0.kind == kind }
                if !items.isEmpty {
                    Section(kind.title) {
                        ForEach(items) { addon in
                            HStack(spacing: 12) {
                                AddonIcon(url: addon.iconURL.flatMap(URL.init(string:)), size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(addon.title).font(.headline)
                                    Text(addon.versionNumber)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                            .swipeActions {
                                Button("Remove", role: .destructive) { store.remove(addon) }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if store.installed.isEmpty {
                ContentUnavailableView("No add-ons installed", systemImage: "tray")
            }
        }
        .navigationTitle("Installed Add-ons")
        .navigationBarTitleDisplayMode(.inline)
    }
}
