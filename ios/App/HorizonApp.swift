import CoreFoundation
import Darwin
import GameController
import SwiftUI
import UIKit

/// UIKit must finish the Play callback before winit takes over the main run loop.
@_silgen_name("horizon_ios_run")
private func horizon_ios_run(
    _ argc: Int32,
    _ argv: UnsafePointer<UnsafePointer<CChar>?>?
) -> Never

@_silgen_name("horizon_ios_pad_connected")
private func horizon_ios_pad_connected(_ family: Int32, _ name: UnsafePointer<CChar>?)

@_silgen_name("horizon_ios_pad_disconnected")
private func horizon_ios_pad_disconnected()

@_silgen_name("horizon_ios_pad_state")
private func horizon_ios_pad_state(
    _ buttons: UInt32,
    _ lx: Float, _ ly: Float,
    _ rx: Float, _ ry: Float,
    _ lt: Float, _ rt: Float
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
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshController() }
        }
        disconnectedObserver = NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshController() }
        }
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
        guard activeController !== controller else {
            sendState(controller)
            return
        }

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
        let name = controller.vendorName ?? controller.productCategory
        name.withCString { horizon_ios_pad_connected(family, $0) }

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
                pad.buttonA.isPressed, pad.buttonB.isPressed,
                pad.buttonX.isPressed, pad.buttonY.isPressed,
                pad.leftShoulder.isPressed, pad.rightShoulder.isPressed,
                pad.leftTrigger.isPressed, pad.rightTrigger.isPressed,
                pad.buttonOptions?.isPressed ?? false, pad.buttonMenu.isPressed,
                pad.leftThumbstickButton?.isPressed ?? false,
                pad.rightThumbstickButton?.isPressed ?? false,
                pad.dpad.up.isPressed, pad.dpad.down.isPressed,
                pad.dpad.left.isPressed, pad.dpad.right.isPressed
            ]
            let bits = pressed.enumerated().reduce(UInt32(0)) { value, entry in
                entry.element ? value | (UInt32(1) << UInt32(entry.offset)) : value
            }
            horizon_ios_pad_state(
                bits,
                pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value,
                pad.rightThumbstick.xAxis.value, pad.rightThumbstick.yAxis.value,
                pad.leftTrigger.value, pad.rightTrigger.value
            )
        } else if let pad = controller.microGamepad {
            let pressed = [
                pad.buttonA.isPressed, false, pad.buttonX.isPressed, false,
                false, false, false, false, false, false, false, false,
                pad.dpad.up.isPressed, pad.dpad.down.isPressed,
                pad.dpad.left.isPressed, pad.dpad.right.isPressed
            ]
            let bits = pressed.enumerated().reduce(UInt32(0)) { value, entry in
                entry.element ? value | (UInt32(1) << UInt32(entry.offset)) : value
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
        WindowGroup {
            LauncherView()
        }
    }
}

struct LauncherView: View {
    @StateObject private var controllers = GameControllerBridge()
    @State private var starting = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.025, green: 0.07, blue: 0.16),
                         Color(red: 0.015, green: 0.025, blue: 0.065)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 28) {
                Spacer()
                Image(systemName: "cube.transparent")
                    .font(.system(size: 62, weight: .light))
                    .foregroundStyle(Color.cyan)
                VStack(spacing: 8) {
                    Text("Horizon")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("JAVA EDITION")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .tracking(4)
                        .foregroundStyle(.white.opacity(0.62))
                }
                Text("A native iOS build of Horizon.")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(.white.opacity(0.72))
                Spacer()
                Button(action: launchGame) {
                    HStack(spacing: 10) {
                        if starting {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "play.fill")
                        }
                        Text(starting ? "Starting…" : "Play")
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                    }
                    .frame(maxWidth: 360)
                    .frame(height: 58)
                    .background(Color.cyan, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(Color(red: 0.015, green: 0.04, blue: 0.08))
                }
                .buttonStyle(.plain)
                .disabled(starting)
                Text("Connect a controller before or during play.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
                Spacer().frame(height: 12)
            }
            .padding(.horizontal, 28)
            .multilineTextAlignment(.center)
        }
        .preferredColorScheme(.dark)
        .task { controllers.start() }
    }

    private func launchGame() {
        guard !starting else { return }
        starting = true
        let arguments = Array(CommandLine.arguments.dropFirst())
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            let pointers = arguments.map { UnsafePointer(strdup($0)!) }
            pointers.withUnsafeBufferPointer {
                horizon_ios_run(Int32($0.count), $0.baseAddress)
            }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
