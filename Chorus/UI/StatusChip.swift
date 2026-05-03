// UI/StatusChip.swift
//
// Small reusable status pill. Never encodes meaning through colour alone —
// always pairs a colour with a symbol + label so colour-blind users and
// Increased Contrast users aren't left guessing.

import SwiftUI

enum ChorusStatus {
    case active
    case idle
    case warning(String)

    var label: String {
        switch self {
        case .active:            return "Active"
        case .idle:              return "Idle"
        case .warning(let text): return text
        }
    }

    var symbol: String {
        switch self {
        case .active:  return "dot.radiowaves.left.and.right"
        case .idle:    return "circle"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .active:  return .green
        case .idle:    return .secondary
        case .warning: return .orange
        }
    }
}

struct StatusChip: View {
    let status: ChorusStatus

    var body: some View {
        Label {
            Text(status.label)
                .font(.caption.weight(.medium))
        } icon: {
            Image(systemName: status.symbol)
                .font(.caption2.weight(.semibold))
                .symbolRenderingMode(.hierarchical)
        }
        .foregroundStyle(status.tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(status.tint.opacity(0.12))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(status.tint.opacity(0.25), lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(status.label)")
    }
}

#Preview {
    VStack(spacing: 8) {
        StatusChip(status: .active)
        StatusChip(status: .idle)
        StatusChip(status: .warning("Driver not loaded"))
    }
    .padding()
}
