// App.swift
//
// Chorus menu-bar app entry point.
//
// Archetype: menu-bar. LSUIElement=true (no Dock icon, no application
// menu bar). The popover driven by MenuBarExtra is the primary surface.
// Settings (⌘,) and About each get their own windows; keyboard shortcuts
// flow through .commands so they work whether or not the popover is open.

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
        .commands {
            ChorusCommands(controller: sessionController)
        }

        Settings {
            SettingsView()
                .environmentObject(sessionController)
        }
    }
}

// MARK: - Menu bar label

/// Dynamic menu-bar label. SF Symbol flips between two states with
/// hierarchical rendering (adapts to light/dark + Increased Contrast
/// automatically). An optional pending-reconnect badge is surfaced via
/// `.symbolRenderingMode(.hierarchical)` rather than a custom overlay so
/// it behaves correctly in menu-bar tinting.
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

/// Keyboard shortcuts + menu items exposed through the system menu bar
/// *when the app is focused*. For a LSUIElement app these surface only
/// as keyboard shortcuts, but doing this via .commands is still the
/// Mac-native path — it keeps every primary action keyboard-reachable
/// and discoverable through menu plumbing if we ever drop LSUIElement.
struct ChorusCommands: Commands {
    @ObservedObject var controller: SessionController

    var body: some Commands {
        // Replace the default "New" item with a no-op; Chorus has no
        // document model. Removing it is the Mac-correct move.
        CommandGroup(replacing: .newItem) { }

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
                if let url = URL(string: "https://github.com/mhadiyusufali/chorus") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}
