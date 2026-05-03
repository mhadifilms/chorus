// UI/DeviceRow.swift
//
// One row per output device. Toggle on the left, name + transport caption
// in the middle, per-device gain slider on the right when the device is
// a session member.

import SwiftUI

struct DeviceRow: View {
    let device: AudioDevice
    @EnvironmentObject private var controller: SessionController

    private var isMember: Bool { controller.session.memberUIDs.contains(device.uid) }

    private var gainBinding: Binding<Double> {
        Binding(
            get: {
                Double(controller.session.targets.first(where: { $0.uid == device.uid })?.gain ?? 1.0)
            },
            set: { newValue in
                controller.setGain(Float(newValue), forUID: device.uid)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle("", isOn: Binding(
                    get: { isMember },
                    set: { _ in controller.toggle(deviceUID: device.uid) }
                ))
                .labelsHidden()

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Image(systemName: iconName)
                            .foregroundStyle(iconTint)
                        Text(device.name)
                            .font(.body)
                    }
                    Text(captionText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if isMember {
                Slider(value: gainBinding, in: 0...1)
                    .controlSize(.small)
            }
        }
    }

    private var iconName: String {
        switch device.transport {
        case .builtIn:     return "laptopcomputer"
        case .bluetooth, .bluetoothLE:
            return device.isAirPodsFamily ? "airpods" : "headphones"
        case .usb:         return "cable.connector"
        case .hdmi, .displayPort: return "tv"
        case .airPlay:     return "airplayaudio"
        case .virtual:     return "waveform"
        case .other:       return "speaker.wave.2"
        }
    }

    private var iconTint: Color {
        if device.isInHFPMode { return .orange }
        if device.transport.isBluetooth { return .blue }
        return .primary
    }

    private var captionText: String {
        var parts: [String] = []
        switch device.transport {
        case .builtIn:    parts.append("Built-in")
        case .usb:        parts.append("USB")
        case .bluetooth:  parts.append("Bluetooth")
        case .bluetoothLE: parts.append("Bluetooth LE")
        case .hdmi:       parts.append("HDMI")
        case .displayPort: parts.append("DisplayPort")
        case .airPlay:    parts.append("AirPlay")
        case .virtual:    parts.append("Virtual")
        case .other:      parts.append("Other")
        }
        if device.isInHFPMode { parts.append("headset mode") }
        if device.nominalSampleRate > 0 {
            parts.append("\(Int(device.nominalSampleRate / 1000)) kHz")
        }
        return parts.joined(separator: " · ")
    }
}
