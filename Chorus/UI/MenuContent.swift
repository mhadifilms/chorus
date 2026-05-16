// UI/MenuContent.swift
//
// Menu-bar popover — the QUICK-CONTROLS surface. The heavy config UI (full
// device list, per-device gains, driver banner copy) lives in MainWindow.
// Keep this small and purposeful: status, one-line summary, master volume,
// Start/Stop, "Open Chorus…", Quit. Everything else is one click away in
// the window.
//
// Target width ~280 px, 5 rows. Designed to read at a glance while you're
// holding a drink in the other hand.

import SwiftUI

struct MenuContent: View {
    @EnvironmentObject private var controller: SessionController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !controller.isDriverLoaded {
                driverBanner
            }

            masterControls

            primaryActionButton

            HStack(spacing: 8) {
                Button {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Open Chorus…", systemImage: "macwindow")
                        .labelStyle(.titleAndIcon)
                }
                .chorusButton(.secondary)
                .keyboardShortcut("o", modifiers: [.command])
                .help("Open the main window (⌘O)")

                Spacer()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .symbolRenderingMode(.hierarchical)
                }
                .chorusButton(.ghost)
                .keyboardShortcut("q", modifiers: [.command])
                .help("Quit Chorus (⌘Q)")
                .accessibilityLabel("Quit Chorus")
            }
        }
        .padding(14)
        .frame(width: 280)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "speaker.wave.2.bubble.left.fill")
                .font(.title3)
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Chorus")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(summaryLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 0)

            StatusChip(status: controller.session.isRunning ? .active : .idle)

            Button {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Image(systemName: "gearshape")
                    .symbolRenderingMode(.hierarchical)
            }
            .chorusButton(.ghost)
            .keyboardShortcut(",", modifiers: [.command])
            .help("Settings (⌘,)")
            .accessibilityLabel("Settings")
        }
    }

    private var summaryLine: String {
        let n = controller.session.memberUIDs.count
        if controller.session.isRunning {
            let names = controller.session.targets
                .prefix(2)
                .map(\.name)
                .joined(separator: ", ")
            if names.isEmpty { return "Active" }
            if controller.session.targets.count > 2 {
                return "Playing to \(names) + \(controller.session.targets.count - 2) more"
            }
            return "Playing to \(names)"
        } else if n == 0 {
            return "No outputs selected"
        } else {
            return "\(n) output\(n == 1 ? "" : "s") ready"
        }
    }

    // MARK: - Driver banner (compact)

    private var driverBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
            Text("Driver not loaded")
                .font(.caption.weight(.medium))
            Spacer(minLength: 0)
            Button("Fix…") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.link)
            .font(.caption)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.orange.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.orange.opacity(0.25), lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Warning: driver not loaded. Open Chorus to fix.")
    }

    // MARK: - Master controls

    private var masterControls: some View {
        HStack(spacing: 10) {
            Button {
                controller.toggleMuted()
            } label: {
                Image(systemName: controller.session.muted
                      ? "speaker.slash.fill"
                      : volumeSymbol(for: controller.session.masterVolume))
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 20)
                    .contentTransition(.symbolEffect(.replace))
            }
            .chorusButton(.ghost)
            .keyboardShortcut("m", modifiers: [.command])
            .help(controller.session.muted ? "Unmute (⌘M)" : "Mute (⌘M)")
            .accessibilityLabel(controller.session.muted ? "Unmute" : "Mute")

            Slider(
                value: Binding(
                    get: { Double(controller.session.masterVolume) },
                    set: { controller.setMasterVolume(Float($0)) }
                ),
                in: 0...1
            )
            .accessibilityLabel("Master volume")
            .accessibilityValue("\(Int(controller.session.masterVolume * 100)) percent")
            .accessibilityHint("Use ⌘ up or ⌘ down to nudge by 5 percent.")

            Text("\(Int(controller.session.masterVolume * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
        }
        .opacity(controller.session.muted ? 0.55 : 1.0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18),
                   value: controller.session.muted)
    }

    // MARK: - Primary action

    @ViewBuilder
    private var primaryActionButton: some View {
        let canStart = !controller.session.memberUIDs.isEmpty && controller.isDriverLoaded

        ChorusGlassContainer {
            if controller.session.isRunning {
                Button {
                    controller.stop()
                } label: {
                    Label("Stop Session", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .chorusButton(.prominent)
                .tint(.red)
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .help("Stop session (⌘⇧S)")
            } else {
                Button {
                    controller.start()
                } label: {
                    Label("Start Session", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .chorusButton(.prominent)
                .disabled(!canStart)
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .help(canStart
                      ? "Start playing to all selected outputs (⌘⇧S)"
                      : controller.isDriverLoaded
                        ? "Select at least one output to start"
                        : "Install the audio driver to start")
            }
        }
    }

    private func volumeSymbol(for volume: Float) -> String {
        switch volume {
        case ..<0.01: return "speaker.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default:      return "speaker.wave.3.fill"
        }
    }
}
