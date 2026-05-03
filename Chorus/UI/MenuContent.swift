// UI/MenuContent.swift
//
// Top-level MenuBarExtra body. Shows a list of discovered output devices,
// a master volume slider, and a start/stop toggle for the session.

import SwiftUI

struct MenuContent: View {
    @EnvironmentObject private var controller: SessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()

            if !controller.isDriverLoaded {
                driverBanner
                Divider()
            }

            deviceList
            Divider()
            masterControls
            Divider()
            footerActions
        }
        .padding(14)
        .frame(width: 320)
    }

    private var header: some View {
        HStack {
            Image(systemName: "speaker.wave.2.bubble.left.fill")
            Text("Chorus")
                .font(.headline)
            Spacer()
            Text(controller.session.isRunning ? "ACTIVE" : "IDLE")
                .font(.caption)
                .foregroundStyle(controller.session.isRunning ? .green : .secondary)
        }
    }

    private var driverBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Driver not loaded")
                .font(.subheadline.bold())
            Text("Install the Chorus audio driver via Scripts/install.sh, then re-launch.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .background(Color.yellow.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var deviceList: some View {
        VStack(alignment: .leading, spacing: 6) {
            if controller.deviceMonitor.devices.isEmpty {
                Text("No output devices found.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(controller.deviceMonitor.devices.filter { !$0.isChorusVirtual }) { device in
                    DeviceRow(device: device)
                }
            }
        }
    }

    private var masterControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Master")
                Spacer()
                Button {
                    controller.setMuted(!controller.session.muted)
                } label: {
                    Image(systemName: controller.session.muted
                          ? "speaker.slash.fill"
                          : "speaker.wave.2.fill")
                }
                .buttonStyle(.borderless)
                .help(controller.session.muted ? "Unmute" : "Mute")
            }
            Slider(
                value: Binding(
                    get: { Double(controller.session.masterVolume) },
                    set: { controller.setMasterVolume(Float($0)) }),
                in: 0...1
            )
        }
    }

    private var footerActions: some View {
        HStack {
            if controller.session.isRunning {
                Button("Stop") { controller.stop() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Start") { controller.start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(controller.session.memberUIDs.isEmpty)
            }
            Spacer()
            Button("Quit Chorus") {
                NSApp.terminate(nil)
            }
        }
    }
}
