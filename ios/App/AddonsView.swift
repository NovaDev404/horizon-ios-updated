import SwiftUI

struct AddonsPanel: View {
    @ObservedObject var store: AddonStore
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Type", selection: $store.kind) {
                        ForEach(AddonKind.allCases) { kind in
                            Text(kind.shortTitle).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        TextField("Search Modrinth", text: $searchText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit(search)
                        Button("Search", action: search)
                            .disabled(store.phase == .loading)
                    }
                } header: {
                    Text("Browse")
                } footer: {
                    Text("Filtered for Minecraft \(ModrinthClient.gameVersion). Downloads are checked against Modrinth's SHA-512 checksum before installation.")
                }

                if store.kind == .mod {
                    Section {
                        Label(
                            "Horizon reads supported data from Java mods. Java bytecode does not run, so client-only performance mods such as Sodium are not supported.",
                            systemImage: "info.circle"
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }

                switch store.phase {
                case .idle:
                    Section {
                        Button("Load popular projects", action: search)
                    }
                case .loading:
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching Modrinth…")
                        }
                    }
                case .failed(let message):
                    Section("Search failed") {
                        Text(message).foregroundStyle(.secondary)
                        Button("Try again", action: search)
                    }
                case .loaded:
                    Section("Results · \(store.total)") {
                        if store.results.isEmpty {
                            ContentUnavailableView.search(text: searchText)
                        }
                        ForEach(store.results) { hit in
                            resultRow(hit)
                        }
                        if store.results.count < store.total {
                            Button {
                                Task { await store.loadMore() }
                            } label: {
                                HStack {
                                    Spacer()
                                    if store.loadingMore { ProgressView() }
                                    Text(store.loadingMore ? "Loading…" : "Load more")
                                    Spacer()
                                }
                            }
                            .disabled(store.loadingMore)
                        }
                    }
                }

                if !store.installed.isEmpty {
                    Section("Installed") {
                        ForEach(store.installed) { addon in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(addon.title).font(.body.weight(.medium))
                                    Text("\(addon.kind.title) · \(addon.versionNumber)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    store.remove(addon)
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add-ons")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if store.phase == .idle { await store.search() }
            }
            .onChange(of: store.kind) { _, _ in search() }
        }
    }

    @ViewBuilder
    private func resultRow(_ hit: ModrinthHit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(hit.title).font(.headline)
                    Text("by \(hit.author) · \(hit.downloads.formatted()) downloads")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if store.isInstalled(hit.id) {
                    Label("Installed", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                } else if let progress = store.progress[hit.id] {
                    ProgressView(value: progress).frame(width: 82)
                } else {
                    Button("Install") { store.install(hit) }
                        .buttonStyle(.borderedProminent)
                }
            }
            Text(hit.description)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(3)
            if let message = store.errors[hit.id] {
                Text(message).font(.caption).foregroundStyle(.red)
            }
            Link(
                "Project page",
                destination: URL(string: "https://modrinth.com/\(hit.kind?.pagePath ?? "mod")/\(hit.slug)")!
            )
            .font(.caption)
        }
        .padding(.vertical, 5)
    }

    private func search() {
        store.query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { await store.search() }
    }
}
