import CoreFoundation
import Darwin
import GameController
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@_silgen_name("horizon_ios_run")
private func horizon_ios_run(_ argc: Int32, _ argv: UnsafePointer<UnsafePointer<CChar>?>?) -> Never

@_silgen_name("horizon_ios_pad_connected")
private func horizon_ios_pad_connected(_ family: Int32, _ name: UnsafePointer<CChar>?)

@_silgen_name("horizon_ios_pad_disconnected")
private func horizon_ios_pad_disconnected()

@_silgen_name("horizon_ios_pad_state")
private func horizon_ios_pad_state(
    _ buttons: UInt32, _ lx: Float, _ ly: Float, _ rx: Float, _ ry: Float, _ lt: Float, _ rt: Float
)

@MainActor
final class GameControllerBridge: ObservableObject {
    private var connectedObserver: NSObjectProtocol?
    private var disconnectedObserver: NSObjectProtocol?
    private weak var activeController: GCController?

    func start() {
        guard connectedObserver == nil else { return }
        connectedObserver = NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.refreshController() } }
        disconnectedObserver = NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.refreshController() } }
        refreshController()
        GCController.startWirelessControllerDiscovery(completionHandler: {})
    }

    private func refreshController() {
        guard let controller = GCController.controllers().first else {
            activeController = nil
            horizon_ios_pad_disconnected()
            horizon_ios_pad_state(0, 0, 0, 0, 0, 0, 0)
            return
        }
        guard activeController !== controller else { sendState(controller); return }
        activeController = controller

        let category = controller.productCategory.lowercased()
        let family: Int32
        if category.contains("playstation") || category.contains("dualsense") || category.contains("dualshock") {
            family = 1
        } else if category.contains("nintendo") || category.contains("switch") || category.contains("joy-con") {
            family = 2
        } else if category.contains("xbox") {
            family = 0
        } else {
            family = -1
        }
        (controller.vendorName ?? controller.productCategory).withCString {
            horizon_ios_pad_connected(family, $0)
        }

        controller.extendedGamepad?.valueChangedHandler = { [weak self, weak controller] _, _ in
            guard let controller else { return }
            Task { @MainActor in self?.sendState(controller) }
        }
        controller.microGamepad?.valueChangedHandler = { [weak self, weak controller] _, _ in
            guard let controller else { return }
            Task { @MainActor in self?.sendState(controller) }
        }
        sendState(controller)
    }

    private func sendState(_ controller: GCController) {
        if let pad = controller.extendedGamepad {
            // Bit order 0...15: south, east, west, north, LB, RB, LT, RT, select, start, LS, RS, up, down, left, right.
            let pressed = [
                pad.buttonA.isPressed, pad.buttonB.isPressed, pad.buttonX.isPressed, pad.buttonY.isPressed,
                pad.leftShoulder.isPressed, pad.rightShoulder.isPressed,
                pad.leftTrigger.isPressed, pad.rightTrigger.isPressed,
                pad.buttonOptions?.isPressed ?? false, pad.buttonMenu.isPressed,
                pad.leftThumbstickButton?.isPressed ?? false, pad.rightThumbstickButton?.isPressed ?? false,
                pad.dpad.up.isPressed, pad.dpad.down.isPressed, pad.dpad.left.isPressed, pad.dpad.right.isPressed
            ]
            let bits = pressed.enumerated().reduce(UInt32(0)) { value, item in
                item.element ? value | (UInt32(1) << UInt32(item.offset)) : value
            }
            horizon_ios_pad_state(
                bits, pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value,
                pad.rightThumbstick.xAxis.value, pad.rightThumbstick.yAxis.value,
                pad.leftTrigger.value, pad.rightTrigger.value
            )
        } else if let pad = controller.microGamepad {
            let pressed = [
                pad.buttonA.isPressed, false, pad.buttonX.isPressed, false,
                false, false, false, false, false, false, false, false,
                pad.dpad.up.isPressed, pad.dpad.down.isPressed, pad.dpad.left.isPressed, pad.dpad.right.isPressed
            ]
            let bits = pressed.enumerated().reduce(UInt32(0)) { value, item in
                item.element ? value | (UInt32(1) << UInt32(item.offset)) : value
            }
            horizon_ios_pad_state(bits, pad.dpad.xAxis.value, pad.dpad.yAxis.value, 0, 0, 0, 0)
        }
    }

    deinit {
        if let connectedObserver { NotificationCenter.default.removeObserver(connectedObserver) }
        if let disconnectedObserver { NotificationCenter.default.removeObserver(disconnectedObserver) }
    }
}

@main
struct HorizonApp: App {
    var body: some Scene {
        WindowGroup { LauncherView() }
    }
}

struct LauncherView: View {
    @StateObject private var controllers = GameControllerBridge()
    @StateObject private var accounts = AccountStore()
    @StateObject private var addons = AddonStore()

    @State private var showingAccounts = false
    @State private var showingResourcePicker = false
    @State private var resourcesReady = PreparedResources.isInstalled
    @State private var importingResources = false
    @State private var starting = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @AppStorage("horizon.offlinePlayerName") private var offlinePlayerName = "Player"
    @AppStorage("horizon.selectedWorld") private var selectedWorld = ""
    @AppStorage("horizon.selectedServer") private var selectedServer = ""

    private var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var body: some View {
        TabView {
            playTab
                .tabItem { Label("Play", systemImage: "play.fill") }
            WorldsPanel(selectedWorld: $selectedWorld, selectedServer: $selectedServer)
                .tabItem { Label("Worlds", systemImage: "globe.americas") }
            GalleryPanel()
                .tabItem { Label("Gallery", systemImage: "photo.on.rectangle") }
            ServersPanel(selectedServer: $selectedServer, selectedWorld: $selectedWorld)
                .tabItem { Label("Servers", systemImage: "server.rack") }
            AddonsPanel(store: addons)
                .tabItem { Label("Add-ons", systemImage: "puzzlepiece.extension.fill") }
            DiagnosticsPanel(offlinePlayerName: $offlinePlayerName)
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(.cyan)
        .preferredColorScheme(.dark)
        .task { controllers.start() }
        .sheet(isPresented: $showingAccounts) {
            AccountsSheet(accounts: accounts).presentationDetents([.medium, .large])
        }
        .fileImporter(
            isPresented: $showingResourcePicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false,
            onCompletion: importResources
        )
        .alert("Horizon", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var playTab: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.025, green: 0.07, blue: 0.16),
                             Color(red: 0.015, green: 0.025, blue: 0.065)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 22) {
                        VStack(spacing: 8) {
                            Image(systemName: "cube.transparent")
                                .font(.system(size: 58, weight: .light))
                                .foregroundStyle(Color.cyan)
                            Text("Horizon")
                                .font(.system(size: 40, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text("JAVA EDITION")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .tracking(4)
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        .padding(.top, 28)

                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Game files", systemImage: "folder").font(.headline)
                                Spacer()
                                Label(resourcesReady ? "Ready" : "Not installed",
                                      systemImage: resourcesReady ? "checkmark.circle.fill" : "exclamationmark.circle")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(resourcesReady ? .green : .orange)
                            }
                            Text("Import a prepared resources folder for Minecraft \(Bundle.main.object(forInfoDictionaryKey: "HorizonMinecraftVersion") as? String ?? "26.4.1"). Horizon checks the exact data version when the game starts.")
                                .font(.footnote).foregroundStyle(.white.opacity(0.67))
                            Button { showingResourcePicker = true } label: {
                                Label(importingResources ? "Importing…" : "Import prepared resources folder",
                                      systemImage: "square.and.arrow.down")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                                    .foregroundStyle(.white)
                            }
                            .disabled(importingResources || starting)
                            if importingResources, let statusMessage {
                                HStack(spacing: 8) {
                                    ProgressView().tint(.cyan)
                                    Text(statusMessage).font(.caption).foregroundStyle(.white.opacity(0.65))
                                }
                            }
                        }
                        .padding(16)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))

                        HStack(spacing: 12) {
                            Image(systemName: accounts.selected == nil ? "person.crop.circle" : "person.crop.circle.fill")
                                .font(.system(size: 28)).foregroundStyle(.cyan)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(accounts.selected?.name ?? "Offline play").font(.headline)
                                Text(accounts.selected == nil
                                     ? "Single-player and LAN are available offline"
                                     : "Microsoft account selected")
                                    .font(.caption).foregroundStyle(.white.opacity(0.58))
                            }
                            Spacer()
                            Button(accounts.selected == nil ? "Sign In" : "Accounts") {
                                showingAccounts = true
                            }
                            .font(.subheadline.weight(.semibold)).tint(.cyan)
                        }
                        .padding(16)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))

                        Button(action: launchGame) {
                            HStack(spacing: 10) {
                                if starting { ProgressView().tint(.black) } else { Image(systemName: "play.fill") }
                                Text(starting ? "Starting…" : "Play")
                                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                            }
                            .frame(maxWidth: 420).frame(height: 58)
                            .background(resourcesReady && !starting ? Color.cyan : Color.gray.opacity(0.45),
                                        in: RoundedRectangle(cornerRadius: 18))
                            .foregroundStyle(.black)
                        }
                        .buttonStyle(.plain)
                        .disabled(starting || !resourcesReady)

                        Text("Touch controls and supported game controllers are available in-game.")
                            .font(.footnote).foregroundStyle(.white.opacity(0.5))
                            .multilineTextAlignment(.center).frame(maxWidth: 440)
                    }
                    .frame(maxWidth: 560).frame(maxWidth: .infinity)
                    .padding(.horizontal, 22).padding(.bottom, 30)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func importResources(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            importingResources = true
            statusMessage = "Copying and checking the selected folder…"
            Task { @MainActor in
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try PreparedResources.install(from: url)
                    }.value
                    resourcesReady = PreparedResources.isInstalled
                    importingResources = false
                    statusMessage = nil
                } catch {
                    importingResources = false
                    statusMessage = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    @MainActor
    private func launchGame() {
        guard !starting, resourcesReady else { return }
        starting = true
        Task<Void, Never> { @MainActor in
            var sessionFile: URL?
            do {
                let resources = documents.appending(path: "resources").path
                var arguments = ["--resources", resources, "--home", documents.path, "--game-dir", documents.path]
                if !selectedServer.isEmpty {
                    guard let server = ServerAddress.validated(selectedServer) else {
                        throw AuthError("The selected server address is invalid.")
                    }
                    arguments += ["--server", server]
                } else if !selectedWorld.isEmpty {
                    guard let world = WorldName.validated(selectedWorld) else {
                        throw AuthError("The selected world name is invalid.")
                    }
                    arguments += ["--world", world]
                }

                if let account = accounts.selected {
                    let credentials = try await accounts.sessionCredentials(for: account)
                    let file = try LaunchSession.write(
                        account: account, accessToken: credentials.accessToken, xuid: credentials.xuid
                    )
                    sessionFile = file
                    arguments += ["--session-file", file.path]
                } else {
                    guard let name = OfflineName.validated(offlinePlayerName) else {
                        throw AuthError("Enter a valid offline player name in Settings.")
                    }
                    arguments += ["--name", name]
                }
                guard FileManager.default.changeCurrentDirectoryPath(documents.path) else {
                    throw AuthError("Horizon couldn't open its private game folder.")
                }

                let argv: [UnsafePointer<CChar>?] = try arguments.map { argument in
                    guard let duplicated = strdup(argument) else {
                        throw AuthError("Horizon couldn't prepare the game launch arguments.")
                    }
                    return UnsafePointer<CChar>(duplicated)
                }
                GameAudio.shared.start()
                CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
                    argv.withUnsafeBufferPointer { buffer -> Void in
                        horizon_ios_run(Int32(buffer.count), buffer.baseAddress)
                    }
                }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            } catch {
                LaunchSession.remove(sessionFile)
                starting = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct AccountsSheet: View {
    @ObservedObject var accounts: AccountStore
    @Environment(\.openURL) private var openURL
    @State private var copiedCode = false
    @State private var pendingRemoval: Account?

    var body: some View {
        NavigationStack {
            List {
                Section("Signed-in accounts") {
                    if accounts.accounts.isEmpty {
                        Text("No Microsoft account is saved. Single-player and LAN play can still be used offline.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(accounts.accounts) { account in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.name).font(.headline)
                                Text(account.id).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if accounts.selected?.id == account.id {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                            }
                            Button("Select") { accounts.selectedID = account.id }
                                .buttonStyle(.borderless)
                        }
                        .swipeActions {
                            Button("Sign Out", role: .destructive) { pendingRemoval = account }
                        }
                    }
                }
                Section {
                    Button {
                        copiedCode = false
                        accounts.startSignIn()
                    } label: { Label("Add Microsoft account", systemImage: "plus") }
                    Button("Play offline") {
                        accounts.selectedID = AccountStore.offlineSelection
                        accounts.cancelSignIn()
                    }
                } footer: {
                    Text("Account tokens are stored in the iOS Keychain. A short-lived private session file is created only when Play is pressed.")
                }
                signInSection
            }
            .navigationTitle("Accounts")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(
                "Sign out of \(pendingRemoval?.name ?? "this account")?",
                isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                titleVisibility: .visible,
                presenting: pendingRemoval
            ) { account in
                Button("Sign Out", role: .destructive) {
                    accounts.signOut(account)
                    pendingRemoval = nil
                }
            } message: { _ in
                Text("This removes the saved sign-in from this device. Game files and worlds are not deleted.")
            }
        }
    }

    @ViewBuilder
    private var signInSection: some View {
        switch accounts.signIn {
        case .idle:
            EmptyView()
        case .requestingCode:
            Section {
                HStack(spacing: 10) { ProgressView(); Text("Requesting a Microsoft sign-in code…") }
            }
        case .code(let code):
            Section("Complete Microsoft sign-in") {
                Text("Open \(code.verificationUri.host() ?? "microsoft.com/link") and enter this code:")
                    .font(.footnote).foregroundStyle(.secondary)
                Text(code.userCode)
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity)
                Button {
                    UIPasteboard.general.string = code.userCode
                    copiedCode = true
                    openURL(code.verificationUri)
                } label: {
                    Label(copiedCode ? "Code copied — open Microsoft" : "Copy code and open Microsoft",
                          systemImage: "arrow.up.right")
                }
                Button("Cancel sign-in", role: .cancel) { accounts.cancelSignIn() }
            }
        case .finishing(let message):
            Section {
                HStack(spacing: 10) { ProgressView(); Text(message) }
            }
        case .failed(let message):
            Section("Sign-in failed") {
                Text(message).foregroundStyle(.red)
                Button("Try again") { accounts.startSignIn() }
                Button("Dismiss") { accounts.cancelSignIn() }
            }
        }
    }
}
