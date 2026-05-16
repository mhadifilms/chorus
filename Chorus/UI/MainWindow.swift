// UI/MainWindow.swift
//
// Primary app surface. Opens on launch, holds the full output list grouped
// into "In Session" and "Available", with a toolbar (status chip, Start/Stop,
// Settings) and a footer master-volume strip.
//
// Companion is the menu-bar popover (MenuContent), which is a thin quick-
// controls surface — the heavy lifting (device list, per-device gains,
// driver status copy) lives here in the window.
//
// Activation policy: when this window is on screen the app is .regular (Dock
// icon + menu bar). When the last window closes we drop to .accessory so
// Chorus fades into a pure menu-bar utility. See ChorusAppActivation.

import SwiftUI

struct MainWindow: View {
    @EnvironmentObject private var controller: SessionController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings

    private var sessionDevices: [AudioDevice] {
        let members = controller.session.memberUIDs
        return controller.deviceMonitor.devices
            .filter { members.contains($0.uid) }
            .sorted { $0.name < $1.name }
    }

    private var availableDevices: [AudioDevice] {
        let members = controller.session.memberUIDs
        return controller.deviceMonitor.devices
            .filter { !members.contains($0.uid) && !$0.isChorusVirtual }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(spacing: 0) {
            scrollBody
            Divider()
            footerVolumeStrip
        }
        .frame(minWidth: 480, minHeight: 420)
        .toolbar { toolbarContent }
        .navigationTitle("Chorus")
        .onAppear { ChorusAppActivation.shared.windowDidOpen() }
        .onDisappear { ChorusAppActivation.shared.windowDidClose() }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            StatusChip(status: controller.session.isRunning ? .active : .idle)
        }

        ToolbarItem(placement: .primaryAction) {
            primaryActionButton
        }

        ToolbarItem(placement: .automatic) {
            Button {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Image(systemName: "gearshape")
                    .symbolRenderingMode(.hierarchical)
            }
            .keyboardShortcut(",", modifiers: [.command])
            .help("Settings (⌘,)")
            .accessibilityLabel("Settings")
        }
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        let canStart = !controller.session.memberUIDs.isEmpty && controller.isDriverLoaded
        if controller.session.isRunning {
            Button {
                controller.stop()
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .tint(.red)
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .help("Stop session (⌘⇧S)")
        } else {
            Button {
                controller.start()
            } label: {
                Label("Start", systemImage: "play.fill")
            }
            .disabled(!canStart)
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .help(canStart
                  ? "Start playing to all selected outputs (⌘⇧S)"
                  : controller.isDriverLoaded
                    ? "Select at least one output to start"
                    : "Install the audio driver to start")
        }
    }

    // MARK: - Body

    private var scrollBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !controller.isDriverLoaded {
                    driverBanner
                }

                if !sessionDevices.isEmpty {
                    deviceSection(
                        title: "In Session",
                        devices: sessionDevices,
                        countSuffix: "playing"
                    )
                }

                deviceSection(
                    title: sessionDevices.isEmpty ? "Outputs" : "Available",
                    devices: availableDevices,
                    countSuffix: "reachable",
                    emptyCopy: sessionDevices.isEmpty
                        ? "Connect speakers, headphones, or AirPods to get started."
                        : nil
                )
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
    }

    private func deviceSection(title: String,
                               devices: [AudioDevice],
                               countSuffix: String,
                               emptyCopy: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.6)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !devices.isEmpty {
                    Text("\(devices.count) \(countSuffix)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            if devices.isEmpty {
                emptyCell(copy: emptyCopy ?? "Nothing here yet.")
            } else {
                VStack(spacing: 6) {
                    ForEach(devices) { device in
                        DeviceRow(
                            device: device,
                            isClock: isClockDevice(device)
                        )
                        .transition(reduceMotion
                                    ? .identity
                                    : .opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.22),
                           value: devices.map(\.id))
            }
        }
    }

    private func emptyCell(copy: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.path.ecg")
                .font(.title2)
                .foregroundStyle(.secondary)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
            Text(copy)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.quaternary.opacity(0.4))
        )
    }

    // MARK: - Driver banner

    private var driverBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .symbolRenderingMode(.hierarchical)
                .font(.title2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Audio driver not loaded")
                    .font(.headline)
                Text("Chorus needs its virtual audio device to route sound to multiple outputs. Run the installer and make sure SIP is disabled.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open installation instructions") {
                    if let url = URL(string: "https://github.com/mhadifilms/chorus#installing-the-driver") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.orange.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.orange.opacity(0.24), lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Footer volume strip

    private var footerVolumeStrip: some View {
        HStack(spacing: 12) {
            Button {
                controller.toggleMuted()
            } label: {
                Image(systemName: controller.session.muted
                      ? "speaker.slash.fill"
                      : volumeSymbol(for: controller.session.masterVolume))
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 22)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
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

            Text("\(Int(controller.session.masterVolume * 100))%")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .opacity(controller.session.muted ? 0.55 : 1.0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18),
                   value: controller.session.muted)
    }

    // MARK: - Helpers

    private func isClockDevice(_ device: AudioDevice) -> Bool {
        guard controller.session.isRunning,
              let clock = Session.chooseClock(among: controller.session.targets)
        else { return false }
        return clock.uid == device.uid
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
