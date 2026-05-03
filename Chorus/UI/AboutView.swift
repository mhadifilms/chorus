// UI/AboutView.swift
//
// About pane. Standard Mac "About" content: app icon, name, version,
// copyright, and a few links. No custom chrome — native typography.

import SwiftUI

struct AboutView: View {
    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "speaker.wave.2.bubble.left.fill")
                .font(.system(size: 56, weight: .regular))
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
                .padding(.top, 12)

            VStack(spacing: 4) {
                Text("Chorus")
                    .font(.title.weight(.semibold))
                Text(version)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text("Play to every speaker in the room at once.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            HStack(spacing: 18) {
                Link("GitHub", destination: URL(string: "https://github.com/mhadiyusufali/chorus")!)
                Link("License", destination: URL(string: "https://github.com/mhadiyusufali/chorus/blob/main/LICENSE")!)
                Link("Report an issue", destination: URL(string: "https://github.com/mhadiyusufali/chorus/issues/new")!)
            }
            .font(.callout)

            Spacer()

            Text("© 2026 — Licensed under Apache 2.0")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    AboutView()
        .frame(width: 480, height: 340)
}
