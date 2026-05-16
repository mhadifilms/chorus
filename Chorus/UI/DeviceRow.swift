// UI/DeviceRow.swift
//
// One output device, rendered as a subtle card. Membership toggle on the
// left, transport icon + name in the middle, badges (clock, HFP warning,
// pending reconnect) trailing. When the device is a member the row
// reveals its per-device gain slider.
//
// Accessibility:
//   * Whole-row semantic grouping so VoiceOver reads one coherent item.
//   * Every status-carrying colour paired with a symbol (HFP = triangle,
//     reconnect = arrow.triangle.2.circlepath, clock = metronome).
//   * Row is focusable — space/return toggles membership.
//   * Context menu exposes "Reveal in Sound Settings" and "Copy UID".

import SwiftUI

struct DeviceRow: View {
    let device: AudioDevice
    var isClock: Bool = false

    @EnvironmentObject private var controller: SessionController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMember: Bool { controller.session.memberUIDs.contains(device.uid) }

    private var target: SessionTarget? {
        controller.session.targets.first(where: { $0.uid == device.uid })
    }

    private var isPendingReconnect: Bool {
        target?.pendingReconnect ?? false
    }

    private var gainBinding: Binding<Double> {
        Binding(
            get: { Double(target?.gain ?? 1.0) },
            set: { controller.setGain(Float($0), forUID: device.uid) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            mainRow

            if isMember {
                gainSlider
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isMember ? Color.accentColor.opacity(0.08) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isMember ? Color.accentColor.opacity(0.24) : Color.secondary.opacity(0.12),
                    lineWidth: 0.5
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isMember)
        .contextMenu { contextMenu }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityValue(isMember ? "Selected" : "Not selected")
        .accessibilityHint("Double-tap to \(isMember ? "remove" : "add") this output.")
        .accessibilityAddTraits(isMember ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Main row

    private var mainRow: some View {
        HStack(spacing: 10) {
            Toggle(
                isOn: Binding(
                    get: { isMember },
                    set: { _ in controller.toggle(deviceUID: device.uid) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityHidden(true) // parent row carries the a11y label

            Image(systemName: iconName)
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(iconTint)
                .frame(width: 22)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.name)
                        .font(.body)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if isPendingReconnect {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .symbolRenderingMode(.hierarchical)
                            .accessibilityHidden(true)
                    }
                }
                Text(captionText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            trailingBadges
        }
    }

    private var gainSlider: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.fill")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Slider(value: gainBinding, in: 0...1)
                .controlSize(.small)
                .accessibilityLabel("\(device.name) volume")
                .accessibilityValue("\(Int((target?.gain ?? 1.0) * 100)) percent")
            Image(systemName: "speaker.wave.3.fill")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("\(Int((target?.gain ?? 1.0) * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
        .padding(.leading, 32) // align under the name, past toggle+icon
    }

    // MARK: - Trailing badges

    @ViewBuilder
    private var trailingBadges: some View {
        HStack(spacing: 6) {
            if device.isInHFPMode {
                badge("HFP", symbol: "exclamationmark.triangle.fill", tint: .orange)
                    .help("Device is in hands-free (HFP) mode — low-quality mono audio. Exit a call or Meet to use high-quality stereo.")
            }
            if isClock {
                badge("Clock", symbol: "metronome", tint: .blue)
                    .help("This device is the session's master clock.")
            }
        }
    }

    private func badge(_ text: String, symbol: String, tint: Color) -> some View {
        Label {
            Text(text)
                .font(.caption2.weight(.semibold))
        } icon: {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
                .symbolRenderingMode(.hierarchical)
        }
        .labelStyle(.titleAndIcon)
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule(style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(tint.opacity(0.25), lineWidth: 0.5)
        )
    }

    // MARK: - Context menu

    @ViewBuilder
    private var contextMenu: some View {
        Button("Reveal in Sound Settings") {
            controller.revealDeviceInSoundSettings(uid: device.uid)
        }

        Button("Copy Device UID") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(device.uid, forType: .string)
        }
    }

    // MARK: - Derived

    private var iconName: String {
        switch device.transport {
        case .builtIn:                 return "laptopcomputer"
        case .bluetooth,
             .bluetoothLE:             return device.isAirPodsFamily ? "airpods" : "headphones"
        case .usb:                     return "cable.connector"
        case .hdmi, .displayPort:      return "tv"
        case .airPlay:                 return "airplayaudio"
        case .virtual, .aggregate:     return "waveform"
        case .other:                   return "speaker.wave.2"
        }
    }

    private var iconTint: Color {
        if isPendingReconnect { return .secondary }
        if device.isInHFPMode { return .orange }
        if device.transport.isBluetooth { return .blue }
        return .primary
    }

    private var captionText: String {
        var parts: [String] = []
        switch device.transport {
        case .builtIn:     parts.append("Built-in")
        case .usb:         parts.append("USB")
        case .bluetooth:   parts.append("Bluetooth")
        case .bluetoothLE: parts.append("Bluetooth LE")
        case .hdmi:        parts.append("HDMI")
        case .displayPort: parts.append("DisplayPort")
        case .airPlay:     parts.append("AirPlay")
        case .virtual:     parts.append("Virtual")
        case .aggregate:   parts.append("Aggregate")
        case .other:       parts.append("Other")
        }
        if device.isInHFPMode { parts.append("headset mode") }
        if isPendingReconnect { parts.append("reconnecting…") }
        if device.nominalSampleRate > 0 {
            parts.append("\(Int(device.nominalSampleRate / 1000)) kHz")
        }
        return parts.joined(separator: " · ")
    }

    private var accessibilityLabel: String {
        var parts: [String] = [device.name, captionText]
        if device.isInHFPMode { parts.append("in hands-free mode") }
        if isClock            { parts.append("session clock") }
        if isPendingReconnect { parts.append("reconnecting") }
        return parts.joined(separator: ", ")
    }
}
