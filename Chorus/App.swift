// App.swift
//
// Chorus app entry point. Three SwiftUI scenes wired off one
// SessionController:
//
//   * MainWindow      — primary app surface with full device list, per-device
//                       gains, Start/Stop, and the master volume strip.
//   * MenuBarExtra    — menu-bar quick controls (status, vol/mute, Start/Stop,
//                       "Open Chorus…", Quit).
//   * Settings        — standard Mac preferences (⌘,): General / Advanced /
//                       About.
//
// Activation archetype: hybrid. Info.plist keeps LSUIElement=true so the app
// starts as an .accessory (no Dock, no top menu bar). When a window opens
// we promote to .regular and get the full Mac-app chrome; when the last
// window closes we drop back to .accessory and live quietly in the menu
// bar. See ChorusAppActivation.
//
// Keyboard shortcuts flow through .commands so they work from whichever
// surface is key (menu popover or window).

import SwiftUI
import os

@main
struct ChorusApp: App {
    private static let bootLog = Logger(subsystem: "so.sync.Chorus", category: "app")

    @StateObject private var sessionController: SessionController = {
        ChorusApp.bootLog.info("Constructing SessionController")
        return SessionController()
    }()

    var body: some Scene {
        Window("Chorus", id: "main") {
            MainWindow()
                .environmentObject(sessionController)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 560, height: 620)
        .commands {
            ChorusCommands(controller: sessionController)
        }

        MenuBarExtra {
            MenuContent()
                .environmentObject(sessionController)
        } label: {
            MenuBarLabel(
                isRunning: sessionController.session.isRunning,
                memberCount: sessionController.session.memberUIDs.count
            )
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(sessionController)
        }
    }
}

// MARK: - Menu bar label

/// Dynamic menu-bar icon. Switches between an idle (speaker-with-bubble)
/// and active (radiating waves) SF Symbol and carries an a11y label that
/// includes the active member count.
struct MenuBarLabel: View {
    let isRunning: Bool
    let memberCount: Int

    var body: some View {
        Label {
            Text("Chorus")
        } icon: {
            Image(systemName: isRunning
                  ? "dot.radiowaves.left.and.right"
                  : "speaker.wave.2.bubble")
                .symbolRenderingMode(.hierarchical)
        }
        .accessibilityLabel(isRunning
                            ? "Chorus, active with \(memberCount) devices"
                            : "Chorus, idle")
    }
}

// MARK: - Commands

/// App-wide commands. Live under the standard Mac menu bar whenever the
/// app is .regular (see ChorusAppActivation) and also register keyboard
/// shortcuts that work from every surface.
struct ChorusCommands: Commands {
    @ObservedObject var controller: SessionController
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // Chorus has no document model; strip "New".
        CommandGroup(replacing: .newItem) { }

        // Make "Show Chorus" reachable via ⌘0 from anywhere.
        CommandGroup(after: .windowArrangement) {
            Button("Chorus") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut("0", modifiers: [.command])
        }

        CommandMenu("Session") {
            Button(controller.session.isRunning ? "Stop Session" : "Start Session") {
                controller.toggleRun()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(!controller.session.isRunning
                      && controller.session.memberUIDs.isEmpty)

            Divider()

            Button(controller.session.muted ? "Unmute" : "Mute") {
                controller.toggleMuted()
            }
            .keyboardShortcut("m", modifiers: [.command])

            Button("Volume Up") { controller.adjustMasterVolume(by: 0.05) }
                .keyboardShortcut(.upArrow, modifiers: [.command])
            Button("Volume Down") { controller.adjustMasterVolume(by: -0.05) }
                .keyboardShortcut(.downArrow, modifiers: [.command])
        }

        CommandGroup(replacing: .help) {
            Button("Chorus Help") {
                if let url = URL(string: "https://github.com/mhadifilms/chorus") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}
