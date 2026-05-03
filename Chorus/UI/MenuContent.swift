// UI/MenuContent.swift
//
// Menu-bar popover. This is the primary surface of the app, so the bar is
// set high: clear hierarchy, animated list, native semantics, full
// keyboard access, accessible colour + symbol pairings.
//
// Layout (top → bottom):
//   1. Header — app title, live status chip, inline settings button.
//   2. Driver banner (only when the driver isn't loaded) — native warning
//      style, not a yellow rectangle.
//   3. Devices section — a scannable list of output devices with a clear
//      empty state, per-row context menu, animated adds/removes.
//   4. Master controls — mute + volume slider, labelled numerically.
//   5. Footer — primary Start/Stop action (prominent), About shortcut,
//      Quit.
//
// Liquid Glass: the popover window itself receives the system glass
// material via MenuBarExtra(.window); our content stays as content (no
// glass-on-glass). The only glass we *add* is on the footer's primary
// action button, via ChorusGlassContainer + .buttonStyle(.glass*).

import SwiftUI

struct MenuContent: View {
    @EnvironmentObject private var controller: SessionController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings

    private var visibleDevices: [AudioDevice] {
        controller.deviceMonitor.devices.filter { !$0.isChorusVirtual }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if !controller.isDriverLoaded {
                driverBanner
            }

            devicesSection
            masterControls
            footer
        }
        .padding(16)
        .frame(minWidth: 340, idealWidth: 340)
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
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            StatusChip(status: controller.session.isRunning ? .active : .idle)

            Button {
                // macOS 14+ SettingsLink equivalent. openSettings works on
                // Sonoma and later.
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .symbolRenderingMode(.hierarchical)
            }
            .chorusButton(.ghost)
            .keyboardShortcut(",", modifiers: [.command])
            .help("Open Settings (⌘,)")
            .accessibilityLabel("Settings")
        }
    }

    private var headerSubtitle: String {
        let n = controller.session.memberUIDs.count
        switch n {
        case 0: return "No outputs selected"
        case 1: return "1 output · plays to one device"
        default: return "\(n) outputs · plays in sync"
        }
    }

    // MARK: - Driver banner

    private var driverBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .symbolRenderingMode(.hierarchical)
                .font(.title3)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Driver not loaded")
                    .font(.subheadline.weight(.semibold))
                Text("Install the Chorus audio driver to continue. One-time setup — see README.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.orange.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.orange.opacity(0.25), lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Warning: driver not loaded. Install the Chorus audio driver to continue.")
    }

    // MARK: - Devices section

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(
                title: "Outputs",
                trailing: visibleDevices.isEmpty ? nil : "\(visibleDevices.count)"
            )

            if visibleDevices.isEmpty {
                emptyDevices
            } else {
                VStack(spacing: 6) {
                    ForEach(visibleDevices) { device in
                        DeviceRow(
                            device: device,
                            isClock: isClockDevice(device)
                        )
                        .transition(reduceMotion
                                    ? .identity
                                    : .opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: visibleDevices.map(\.id))
            }
        }
    }

    private var emptyDevices: some View {
        VStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
                .font(.title)
                .foregroundStyle(.secondary)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
            Text("No output devices found")
                .font(.callout.weight(.medium))
            Text("Connect speakers, headphones, or AirPods to get started.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.quaternary.opacity(0.4))
        )
    }

    private func isClockDevice(_ device: AudioDevice) -> Bool {
        guard controller.session.isRunning,
              let clock = Session.chooseClock(among: controller.session.targets)
        else { return false }
        return clock.uid == device.uid
    }

    // MARK: - Master controls

    private var masterControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(title: "Master", trailing: "\(Int(controller.session.masterVolume * 100))%")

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
                .accessibilityHint("Adjust master volume. Use ⌘ up or ⌘ down to nudge by 5 percent.")
            }
            .opacity(controller.session.muted ? 0.55 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: controller.session.muted)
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

    // MARK: - Footer

    private var footer: some View {
        ChorusGlassContainer(spacing: 8) {
            HStack(spacing: 8) {
                primaryActionButton

                Spacer()

                Button("Quit", systemImage: "power") {
                    NSApp.terminate(nil)
                }
                .labelStyle(.iconOnly)
                .chorusButton(.secondary)
                .keyboardShortcut("q", modifiers: [.command])
                .help("Quit Chorus (⌘Q)")
                .accessibilityLabel("Quit Chorus")
            }
        }
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        let canStart = !controller.session.memberUIDs.isEmpty && controller.isDriverLoaded
        if controller.session.isRunning {
            Button("Stop", systemImage: "stop.fill") { controller.stop() }
                .labelStyle(.titleAndIcon)
                .chorusButton(.prominent)
                .tint(.red)
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .help("Stop session (⌘⇧S)")
        } else {
            Button("Start Session", systemImage: "play.fill") { controller.start() }
                .labelStyle(.titleAndIcon)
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

    // MARK: - Shared

    private func sectionHeader(title: String, trailing: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .tracking(0.5)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
