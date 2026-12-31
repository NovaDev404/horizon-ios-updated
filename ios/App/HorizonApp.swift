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
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var tab: LauncherMainTab = .play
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

    private var minecraftVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "HorizonMinecraftVersion") as? String ?? "26.4.1"
    }

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                NavigationSplitView {
                    VStack(alignment: .leading, spacing: 28) {
                        HStack(spacing: 12) {
                            Image(systemName: "cube.transparent")
                                .font(.system(size: 30, weight: .light))
                                .foregroundStyle(KellyLauncherTheme.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Horizon").font(.system(.title3, design: .rounded).bold())
                                Text("JAVA EDITION").font(.caption2.weight(.medium)).tracking(1.5).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 12)
                        VStack(spacing: 8) {
                            navigationItem(.play, title: "Play", icon: "play.fill")
                            navigationItem(.addons, title: "Add-ons", icon: "puzzlepiece.extension.fill")
                            navigationItem(.settings, title: "Settings", icon: "gearshape.fill")
                            navigationItem(.search, title: "Search", icon: "magnifyingglass")
                        }
                        Spacer()
                    }
                    .padding(20)
                    .padding(.top, 12)
                    .background(Color(uiColor: .systemGroupedBackground))
                    .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 280)
                } detail: {
                    selectedTabView
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                TabView(selection: $tab) {
                    playTab
                        .tabItem { Label("Play", systemImage: "play.fill") }
                        .tag(LauncherMainTab.play)
                    addonsTab
                        .tabItem { Label("Add-ons", systemImage: "puzzlepiece.extension.fill") }
                        .tag(LauncherMainTab.addons)
                    settingsTab
                        .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                        .tag(LauncherMainTab.settings)
                    searchTab
                        .tabItem { Label("Search", systemImage: "magnifyingglass") }
                        .tag(LauncherMainTab.search)
                }
            }
        }
        .tint(KellyLauncherTheme.accent)
        .task { controllers.start() }
        .sheet(isPresented: $showingAccounts) {
            NavigationStack {
                LauncherAccountsScreen(accounts: accounts)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingAccounts = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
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

    @ViewBuilder
    private var selectedTabView: some View {
        switch tab {
        case .play: playTab
        case .addons: addonsTab
        case .settings: settingsTab
        case .search: searchTab
        }
    }

    private var playTab: some View {
        LauncherPlayScreen(
            version: minecraftVersion,
            resourcesReady: resourcesReady,
            installing: importingResources,
            starting: starting,
            statusMessage: statusMessage,
            account: accounts.selected,
            addonCount: addons.installed.count,
            onAccounts: { showingAccounts = true },
            onInstall: { showingResourcePicker = true },
            onPlay: launchGame,
            onRemove: removePreparedResources
        )
    }

    private var addonsTab: some View {
        AddonsView().environmentObject(addons)
    }

    private var settingsTab: some View {
        LauncherSettingsScreen(
            accounts: accounts,
            offlinePlayerName: $offlinePlayerName,
            selectedWorld: $selectedWorld,
            selectedServer: $selectedServer
        )
    }

    private var searchTab: some View {
        LauncherSearchScreen(
            store: addons,
            onAccounts: { showingAccounts = true },
            onSettings: { tab = .settings },
            onAddons: { tab = .addons }
        )
        .environmentObject(addons)
    }

    private func navigationItem(_ destination: LauncherMainTab, title: String, icon: String) -> some View {
        Button {
            tab = destination
        } label: {
            Label(title, systemImage: icon)
                .font(.system(.body, design: .rounded).weight(tab == destination ? .semibold : .medium))
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.horizontal, 16)
                .foregroundStyle(tab == destination ? KellyLauncherTheme.accent : Color.secondary)
                .background(
                    tab == destination ? KellyLauncherTheme.notice : .clear,
                    in: RoundedRectangle(cornerRadius: 18)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("launcher-nav-\(String(describing: destination))")
        .accessibilityAddTraits(tab == destination ? .isSelected : [])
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

    private func removePreparedResources() {
        do {
            try FileManager.default.removeItem(at: PreparedResources.destination)
            resourcesReady = false
        } catch {
            errorMessage = error.localizedDescription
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
