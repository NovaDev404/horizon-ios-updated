import Darwin
import Foundation
import SwiftUI

enum WorldName {
    static func validated(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 64, name != ".", name != "..",
              !name.hasPrefix("."), !name.hasSuffix("."),
              !name.contains("/"), !name.contains("\\"), !name.contains(":"),
              !name.contains("*"), !name.contains("?"), !name.contains("<"),
              !name.contains(">"), !name.contains("|"), !name.contains("\""),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              name.utf8.count <= 128 else { return nil }
        return name
    }
}

enum ServerAddress {
    static func validated(_ raw: String) -> String? {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, !address.contains(where: { $0.isWhitespace }),
              !address.contains("/"), !address.contains("\\"), !address.contains("@"),
              !address.contains("?"), !address.contains("#") else { return nil }

        let host: String
        let portText: String?
        if address.hasPrefix("[") {
            guard let end = address.firstIndex(of: "]") else { return nil }
            host = String(address[address.index(after: address.startIndex)..<end])
            let rest = address[address.index(after: end)...]
            if rest.isEmpty {
                portText = nil
            } else {
                guard rest.first == ":" else { return nil }
                portText = String(rest.dropFirst())
            }
            guard !host.isEmpty else { return nil }
        } else {
            let pieces = address.split(separator: ":", omittingEmptySubsequences: false)
            guard pieces.count <= 2 else { return nil } // IPv6 must use [brackets].
            host = String(pieces[0])
            portText = pieces.count == 2 ? String(pieces[1]) : nil
        }

        guard !host.isEmpty, host.count <= 253 else { return nil }
        if address.hasPrefix("[") {
            var ipv6 = in6_addr()
            guard host.withCString({ inet_pton(AF_INET6, $0, &ipv6) }) == 1 else { return nil }
        } else {
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard labels.allSatisfy({ label in
                !label.isEmpty && label.count <= 63 &&
                (label.first!.isLetter || label.first!.isNumber) &&
                (label.last!.isLetter || label.last!.isNumber) &&
                label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
            }) else { return nil }
        }

        if let portText {
            guard let port = Int(portText), (1...65535).contains(port) else { return nil }
            return "\(host.contains(":") ? "[\(host)]" : host):\(port)"
        }
        return host.contains(":") ? "[\(host)]" : host
    }
}

struct WorldsPanel: View {
    @Binding var selectedWorld: String
    @Binding var selectedServer: String
    @State private var newWorldName = ""
    @State private var message: String?

    private var worlds: [String] {
        let folder = URL.documentsDirectory.appending(path: "saves", directoryHint: .isDirectory)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return entries.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true else { return nil }
            return url.lastPathComponent
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        selectedWorld = ""
                        selectedServer = ""
                    } label: {
                        HStack {
                            Label("Title screen", systemImage: "house")
                            Spacer()
                            if selectedWorld.isEmpty && selectedServer.isEmpty {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                } footer: {
                    Text("Start Horizon at the title screen without opening a saved world or joining a server.")
                }

                Section("Saved worlds") {
                    if worlds.isEmpty {
                        ContentUnavailableView(
                            "No saved worlds",
                            systemImage: "globe",
                            description: Text("Worlds appear here after you create or import them into Horizon's saves folder.")
                        )
                    }
                    ForEach(worlds, id: \.self) { world in
                        Button {
                            selectedWorld = world
                            selectedServer = ""
                            message = nil
                        } label: {
                            HStack {
                                Label(world, systemImage: "globe.americas.fill")
                                Spacer()
                                if selectedWorld == world && selectedServer.isEmpty {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }

                Section("Create a world") {
                    TextField("World name", text: $newWorldName)
                        .textInputAutocapitalization(.words)
                    Button("Create and select") {
                        guard let world = WorldName.validated(newWorldName) else {
                            message = "Use a name up to 64 characters without path separators or file-system reserved characters."
                            return
                        }
                        selectedWorld = world
                        selectedServer = ""
                        newWorldName = ""
                        message = "“\(world)” will be created the next time you press Play."
                    }
                    .disabled(newWorldName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Worlds")
        }
    }
}

struct ServersPanel: View {
    @Binding var selectedServer: String
    @Binding var selectedWorld: String
    @State private var draft = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Server address") {
                    TextField("play.example.net:25565", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("Use this server") {
                        guard let address = ServerAddress.validated(draft) else {
                            error = "Enter a valid host name or IP address, optionally followed by a port from 1 to 65535. Put IPv6 addresses in square brackets."
                            return
                        }
                        selectedServer = address
                        selectedWorld = ""
                        draft = address
                        error = nil
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }

                Section("Selected") {
                    if selectedServer.isEmpty {
                        Text("No server selected. Horizon will open the title screen or selected world.")
                            .foregroundStyle(.secondary)
                    } else {
                        Label(selectedServer, systemImage: "server.rack")
                        Button("Clear selected server", role: .destructive) {
                            selectedServer = ""
                            draft = ""
                            error = nil
                        }
                    }
                }

                Section {
                    Text("The selected server is joined when you press Play. Signed-in Microsoft accounts are used when selected; offline servers use the player name in Settings.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Servers")
            .onAppear { draft = selectedServer }
        }
    }
}
enum OfflineName {
    static func validated(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 16,
              value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 }) else {
            return nil
        }
        return value
    }
}
