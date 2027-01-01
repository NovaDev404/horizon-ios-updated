import SwiftUI
import UIKit


/// Kelly's actual Play hero: the supplied world screenshot, softly blurred towards
/// the bottom and darkened with the same vertical fade as the reference launcher.
private struct KellyBlurredHero: View {
    var body: some View {
        ZStack {
            Image("LauncherHero")
                .resizable()
                .scaledToFill()
            if #available(iOS 18.0, *) {
                Image("LauncherHero")
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 28, opaque: true)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.42),
                                .init(color: .black, location: 0.67)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
            }
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.35),
                    .init(color: .black.opacity(0.45), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .clipped()
    }
}

private extension View {
    @ViewBuilder
    func kellyLauncherGlassInteractive() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            self.background(.regularMaterial, in: Capsule())
        }
    }

    @ViewBuilder
    func kellyLauncherGlassTint(_ tint: Color) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.tint(tint).interactive(), in: .capsule)
        } else {
            self.background(tint, in: Capsule())
        }
    }
}

/// Visual language and navigation used by Kelly-Inc's native Horizon launcher.
/// The current 26.4 game/session integration remains owned by ios/App.
enum KellyLauncherTheme {
    static let accent = Color(red: 0.851, green: 0.282, blue: 0.169)
    static let border = Color(uiColor: .separator).opacity(0.28)
    static let notice = accent.opacity(0.12)
}

enum LauncherMainTab: Hashable {
    case play, addons, settings, search
}

/// The Play page follows Kelly-Inc's hero, account button and device-details layout,
/// while its actions call the current Horizon 26.4 launch/resource implementation.
struct LauncherPlayScreen: View {
    let version: String
    let resourcesReady: Bool
    let installing: Bool
    let starting: Bool
    let statusMessage: String?
    let account: Account?
    let addonCount: Int
    let onAccounts: () -> Void
    let onInstall: () -> Void
    let onPlay: () -> Void
    let onRemove: () -> Void

    @State private var confirmRemove = false

    private var status: String {
        if starting { return "Starting Horizon…" }
        if installing { return statusMessage ?? "Installing game files…" }
        return resourcesReady ? "Ready to play" : "Game files need installing"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    hero.frame(height: 540)
                    details.padding(.horizontal, 20).padding(.top, 4)
                }
                .padding(.bottom, 32)
            }
            .ignoresSafeArea(edges: .top)
            .background(Color(uiColor: .systemGroupedBackground))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onAccounts) {
                        HStack(spacing: 8) {
                            if let account {
                                LauncherPlayerHead(url: account.skinURL, size: 22)
                                Text(account.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            } else {
                                Image(systemName: "person.crop.circle")
                                Text("Sign In").font(.subheadline.weight(.semibold))
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .accessibilityLabel(account.map { "Account \($0.name)" } ?? "Sign in")
                    .disabled(starting || installing)
                }
            }
        }
        .tint(KellyLauncherTheme.accent)
        .confirmationDialog(
            "Remove the game files?",
            isPresented: $confirmRemove,
            titleVisibility: .visible
        ) {
            Button("Remove Game Files", role: .destructive, action: onRemove)
        } message: {
            Text("Your worlds and add-ons are kept. You can install the game files again later.")
        }
        .animation(.easeInOut(duration: 0.3), value: resourcesReady)
        .animation(.easeInOut(duration: 0.3), value: installing)
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            KellyBlurredHero()
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                Text("Minecraft \(version)")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .kellyLauncherGlassInteractive()

                Text("Horizon")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .tracking(-1.2)

                Text(status)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .monospacedDigit()

                if installing {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text(statusMessage ?? "Installing game files…")
                            .font(.subheadline.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .padding(.horizontal, 18)
                    .background(KellyLauncherTheme.accent.opacity(0.62), in: Capsule())
                } else if starting {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text("Starting Horizon")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .kellyLauncherGlassTint(KellyLauncherTheme.accent)
                } else if resourcesReady {
                    HStack(spacing: 12) {
                        Button(action: onPlay) {
                            Label("Play", systemImage: "play.fill")
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .kellyLauncherGlassTint(KellyLauncherTheme.accent)

                        Menu {
                            Button(role: .destructive) {
                                confirmRemove = true
                            } label: {
                                Label("Remove Game Files", systemImage: "trash")
                            }
                            Button(action: onInstall) {
                                Label("Reinstall Game Files", systemImage: "arrow.clockwise")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(width: 56, height: 56)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .kellyLauncherGlassInteractive()
                        .frame(width: 56, height: 56)
                        .accessibilityLabel("More")
                    }
                } else {
                    Button(action: onInstall) {
                        Label("Download", systemImage: "arrow.down")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .kellyLauncherGlassTint(KellyLauncherTheme.accent)
                    .disabled(installing || starting)
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
            .padding(20)
            .padding(.bottom, 8)
        }
        .clipped()
        .animation(.easeInOut(duration: 0.35), value: resourcesReady)
        .animation(.easeInOut(duration: 0.35), value: installing)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This iPhone")
                .font(.title3.bold())

            VStack(spacing: 0) {
                infoRow("Minecraft", version)
                Divider().padding(.leading, 16)
                infoRow("Game files", resourcesReady ? "Installed" : "Not installed")
                Divider().padding(.leading, 16)
                infoRow("Add-ons", addonCount == 0 ? "None" : "\(addonCount) installed")
            }
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 22)
            )
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(KellyLauncherTheme.border))
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        LabeledContent(title, value: value)
            .monospacedDigit()
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
    }
}

/// Skin head preview used by the account button and account picker.
struct LauncherPlayerHead: View {
    let url: URL?
    var size: CGFloat = 32
    @State private var face: UIImage?

    var body: some View {
        Group {
            if let face {
                Image(uiImage: face).resizable().interpolation(.none)
            } else {
                Image(systemName: "person.crop.square.fill")
                    .resizable()
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18))
        .task(id: url) { face = await Self.load(url) }
        .accessibilityHidden(true)
    }

    private static func load(_ url: URL?) async -> UIImage? {
        guard let url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let skin = UIImage(data: data)?.cgImage,
              let base = skin.cropping(to: CGRect(x: 8, y: 8, width: 8, height: 8)) else {
            return nil
        }
        let hat = skin.cropping(to: CGRect(x: 40, y: 8, width: 8, height: 8))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            context.cgContext.interpolationQuality = .none
            context.cgContext.translateBy(x: 0, y: 8)
            context.cgContext.scaleBy(x: 1, y: -1)
            context.cgContext.draw(base, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            if let hat {
                context.cgContext.draw(hat, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            }
        }
    }
}

/// Account management keeps Kelly-Inc's device-code flow, selection behaviour and visual hierarchy.
struct LauncherAccountsScreen: View {
    @ObservedObject var accounts: AccountStore
    @State private var showingSignIn = false
    @State private var pendingSignOut: Account?

    var body: some View {
        List {
            if !accounts.accounts.isEmpty {
                Section {
                    ForEach(accounts.accounts) { account in
                        Button {
                            accounts.selectedID = account.id
                        } label: {
                            HStack(spacing: 12) {
                                LauncherPlayerHead(url: account.skinURL, size: 36)
                                Text(account.name).foregroundStyle(.primary)
                                Spacer()
                                if accounts.selected?.id == account.id {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        .swipeActions {
                            Button("Sign Out", role: .destructive) {
                                pendingSignOut = account
                            }
                        }
                    }
                } footer: {
                    Text("The selected account is used to play online.")
                }
            }

            Section {
                Button {
                    accounts.startSignIn()
                    showingSignIn = true
                } label: {
                    Label("Add Microsoft Account", systemImage: "plus")
                }

                Button {
                    accounts.selectedID = AccountStore.offlineSelection
                    accounts.cancelSignIn()
                } label: {
                    Label("Play Offline", systemImage: "person.crop.circle")
                }
            } footer: {
                if accounts.accounts.isEmpty {
                    Text("Sign in with the Microsoft account that owns Minecraft Java Edition to join online servers. Single-player and LAN work without an account.")
                }
            }
        }
        .navigationTitle("Accounts")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingSignIn, onDismiss: {
            if accounts.signIn != .idle { accounts.cancelSignIn() }
        }) {
            MicrosoftSignInSheet(accounts: accounts) { showingSignIn = false }
        }
        .confirmationDialog(
            "Sign out of \(pendingSignOut?.name ?? "")?",
            isPresented: Binding(get: { pendingSignOut != nil }, set: { if !$0 { pendingSignOut = nil } }),
            titleVisibility: .visible,
            presenting: pendingSignOut
        ) { account in
            Button("Sign Out", role: .destructive) { accounts.signOut(account) }
        } message: { _ in
            Text("Its sign-in is removed from this iPhone. Your worlds stay.")
        }
    }
}

private struct MicrosoftSignInSheet: View {
    @ObservedObject var accounts: AccountStore
    @Environment(\.openURL) private var openURL
    let close: () -> Void
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                switch accounts.signIn {
                case .idle:
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(KellyLauncherTheme.accent)
                        Text("Microsoft account ready").font(.headline)
                        Button("Done", action: close).buttonStyle(.borderedProminent)
                    }
                    .frame(maxHeight: .infinity)
                case .requestingCode:
                    ProgressView("Asking Microsoft for a code").frame(maxHeight: .infinity)
                case .code(let code):
                    VStack(spacing: 20) {
                        Text("Enter this code at \(code.verificationUri.host() ?? "microsoft.com/link")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Text(code.userCode)
                            .font(.system(size: 40, weight: .bold, design: .monospaced))
                            .tracking(4)
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = code.userCode
                            copied = true
                            openURL(code.verificationUri)
                        } label: {
                            Label(copied ? "Code Copied, Open Again" : "Copy Code and Open Microsoft",
                                  systemImage: copied ? "checkmark" : "arrow.up.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(KellyLauncherTheme.accent)
                    }
                    .frame(maxHeight: .infinity)
                case .finishing(let step):
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(step).font(.headline)
                    }
                    .frame(maxHeight: .infinity)
                case .failed(let message):
                    ContentUnavailableView {
                        Label("Sign-in didn't finish", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try Again") { accounts.startSignIn() }
                    }
                }
            }
            .padding(24)
            .navigationTitle("Microsoft Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        accounts.cancelSignIn()
                        close()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Kelly-Inc-style settings index. Current worlds, servers, gallery and diagnostic
/// screens remain available rather than being discarded to imitate an older build.
struct LauncherSettingsScreen: View {
    @ObservedObject var accounts: AccountStore
    @Binding var offlinePlayerName: String
    @Binding var selectedWorld: String
    @Binding var selectedServer: String

    var body: some View {
        NavigationStack {
            List {
                Section("Game") {
                    NavigationLink {
                        WorldsPanel(selectedWorld: $selectedWorld, selectedServer: $selectedServer)
                    } label: {
                        Label("Worlds", systemImage: "globe.americas")
                    }
                    NavigationLink {
                        ServersPanel(selectedServer: $selectedServer, selectedWorld: $selectedWorld)
                    } label: {
                        Label("Servers", systemImage: "server.rack")
                    }
                    NavigationLink {
                        GalleryPanel()
                    } label: {
                        Label("Screenshots", systemImage: "photo.on.rectangle")
                    }
                }

                Section("Account") {
                    NavigationLink {
                        LauncherAccountsScreen(accounts: accounts)
                    } label: {
                        Label("Microsoft Account", systemImage: "person.crop.circle")
                    }
                }

                Section("Preferences & Support") {
                    NavigationLink {
                        DiagnosticsPanel(offlinePlayerName: $offlinePlayerName)
                    } label: {
                        Label("Settings & Diagnostics", systemImage: "gearshape")
                    }
                }
            }
            .navigationTitle("Settings")
        }
    }
}

/// Search combines launcher destinations with Modrinth results, following Kelly-Inc's
/// searchable launcher index without changing the current add-on installation backend.
private struct LauncherShortcut: Identifiable {
    let title: String
    let detail: String
    let symbol: String
    var id: String { title }
}

struct LauncherSearchScreen: View {
    @ObservedObject var store: AddonStore
    let onAccounts: () -> Void
    let onSettings: () -> Void
    let onAddons: () -> Void

    @State private var query = ""
    @State private var hits: [ModrinthHit] = []
    @State private var phase: SearchPhase = .idle

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var shortcuts: [LauncherShortcut] {
        [
            LauncherShortcut(title: "Accounts", detail: "Account", symbol: "person.crop.circle"),
            LauncherShortcut(title: "Add-ons", detail: "Browse and manage Modrinth add-ons", symbol: "puzzlepiece.extension"),
            LauncherShortcut(title: "Settings", detail: "Preferences, logs and release notes", symbol: "gearshape"),
            LauncherShortcut(title: "Worlds", detail: "Choose or create a saved world", symbol: "globe.americas"),
            LauncherShortcut(title: "Servers", detail: "Choose a multiplayer server", symbol: "server.rack"),
            LauncherShortcut(title: "Screenshots", detail: "View and share screenshots", symbol: "photo.on.rectangle")
        ]
    }

    var body: some View {
        NavigationStack {
            List {
                if trimmed.isEmpty {
                    Section("Launcher") {
                        shortcutRows
                    }
                } else {
                    let matches = shortcuts.filter {
                        ($0.title + " " + $0.detail).localizedCaseInsensitiveContains(trimmed)
                    }
                    if !matches.isEmpty {
                        Section("Launcher") {
                            ForEach(matches) { item in
                                shortcut(item)
                            }
                        }
                    }
                    Section("Modrinth") {
                        switch phase {
                        case .idle:
                            ProgressView().frame(maxWidth: .infinity)
                        case .loading where hits.isEmpty:
                            ProgressView().frame(maxWidth: .infinity)
                        case .failed(let message):
                            Label(message, systemImage: "wifi.exclamationmark")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        case .loaded where hits.isEmpty:
                            Text("No add-ons match “\(trimmed)”")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        default:
                            ForEach(hits) { hit in
                                NavigationLink(value: hit) {
                                    AddonRow(hit: hit)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Search")
            .navigationDestination(for: ModrinthHit.self) {
                AddonDetailView(hit: $0, kind: $0.kind ?? .mod)
            }
        }
        .searchable(text: $query, prompt: "Settings, add-ons")
        .task(id: trimmed) {
            guard !trimmed.isEmpty else {
                hits = []
                phase = .idle
                return
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            phase = .loading
            do {
                let result = try await store.client.searchAll(trimmed)
                guard !Task.isCancelled else { return }
                hits = result.hits
                phase = .loaded
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    @ViewBuilder
    private var shortcutRows: some View {
        ForEach(shortcuts) { item in
            shortcut(item)
        }
    }

    @ViewBuilder
    private func shortcut(_ item: LauncherShortcut) -> some View {
        Button {
            switch item.title {
            case "Accounts": onAccounts()
            case "Add-ons": onAddons()
            default: onSettings()
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.symbol)
                    .frame(width: 28)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).foregroundStyle(.primary)
                    Text(item.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func searchResult(_ hit: ModrinthHit) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: hit.icon) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "shippingbox").foregroundStyle(.tertiary)
            }
            .frame(width: 42, height: 42)
            .background(Color(uiColor: .tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text(hit.title).font(.headline).lineLimit(1)
                Text(hit.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text("\(hit.downloads.formatted()) downloads")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            if store.isInstalled(hit.id) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else if let progress = store.progress[hit.id] {
                ProgressView(value: progress).frame(width: 38)
            } else {
                Button("Install") { store.install(hit) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 3)
    }
}
