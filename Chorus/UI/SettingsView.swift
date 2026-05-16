// UI/SettingsView.swift
//
// Native Preferences window (⌘,). Three tabs: General, Advanced, About.
// Uses Form's grouped style so we inherit macOS's standard inspector
// look. No custom backgrounds, no glass — Settings is content.

import SwiftUI
import ServiceManagement

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "slider.horizontal.3") }
                .tag(SettingsTab.general)

            AdvancedSettingsView()
                .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
                .tag(SettingsTab.advanced)

            AboutView()
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        .frame(width: 480, height: 340)
        .onAppear { ChorusAppActivation.shared.windowDidOpen() }
        .onDisappear { ChorusAppActivation.shared.windowDidClose() }
    }

    private enum SettingsTab: Hashable { case general, advanced, about }
}

// MARK: - General

private struct GeneralSettingsView: View {
    @AppStorage("chorus.launchAtLogin") private var launchAtLogin = false
    @AppStorage("chorus.autoStartOnLaunch") private var autoStartOnLaunch = false
    @AppStorage("chorus.defaultGain") private var defaultGainPct = 100

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        setLaunchAtLogin(enabled)
                    }
                    .help("Start Chorus automatically when you sign in to macOS.")

                Toggle("Start session on launch", isOn: $autoStartOnLaunch)
                    .help("If at least one device is selected, start the session as soon as the app opens.")
            } header: {
                Text("Startup")
            }

            Section {
                LabeledContent("New devices join at") {
                    HStack(spacing: 8) {
                        Slider(value: Binding(
                            get: { Double(defaultGainPct) },
                            set: { defaultGainPct = Int($0.rounded()) }
                        ), in: 0...100, step: 5)
                        Text("\(defaultGainPct)%")
                            .font(.callout.monospacedDigit())
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                .help("Initial per-device gain for a device you've just added to the session.")
            } header: {
                Text("Defaults")
            }
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // Silently leave setting as-is; the toggle reflects the last
                // successful state at next launch.
            }
        }
    }
}

// MARK: - Advanced

private struct AdvancedSettingsView: View {
    @EnvironmentObject private var controller: SessionController

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: controller.isDriverLoaded
                          ? "checkmark.seal.fill" : "exclamationmark.seal.fill")
                        .foregroundStyle(controller.isDriverLoaded ? .green : .orange)
                        .symbolRenderingMode(.hierarchical)
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(controller.isDriverLoaded ? "Driver loaded" : "Driver not loaded")
                            .font(.headline)
                        Text(controller.isDriverLoaded
                             ? "Chorus is talking to the virtual audio device."
                             : "Install the audio driver to use Chorus. This requires a one-time sudo step.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)

                if !controller.isDriverLoaded {
                    Button("Show Installation Instructions…") {
                        if let url = URL(string: "https://github.com/mhadifilms/chorus#installing-the-driver") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            } header: {
                Text("Audio Driver")
            }

            Section {
                LabeledContent("Master volume") {
                    Text("\(Int(controller.session.masterVolume * 100))%")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Members") {
                    Text("\(controller.session.memberUIDs.count)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                LabeledContent("State") {
                    Text(controller.session.isRunning ? "Active" : "Idle")
                        .foregroundStyle(controller.session.isRunning ? .green : .secondary)
                }
            } header: {
                Text("Status")
            } footer: {
                Text("For detailed driver statistics (per-target drift, underruns), see the README's troubleshooting section.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
