// UI/GlassCompat.swift
//
// Liquid Glass availability shim. Chorus targets macOS 14+, but the
// `glassEffect`, `GlassEffectContainer`, and `.glass / .glassProminent`
// button styles are macOS 26+ (Tahoe). These helpers use the real Liquid
// Glass material when it exists and fall back to the pre-Tahoe material
// vocabulary (ultraThinMaterial / .bordered / .borderedProminent) otherwise.
//
// The intent is to keep call-sites clean and consistent regardless of
// deployment target, per the "prefer system components" rule.

import SwiftUI

// MARK: - glass container

/// Container that hosts multiple glass views and — on macOS 26+ — lets them
/// share a sampling region for more efficient rendering and smooth morphing
/// transitions. Falls through to a plain VStack on older macOS.
struct ChorusGlassContainer<Content: View>: View {
    let spacing: CGFloat?
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing ?? 8) { content() }
        } else {
            content()
        }
    }
}

// MARK: - glass surface modifier

/// Applies a Liquid Glass surface on macOS 26+, or a thin material + hairline
/// stroke on 14-25. Used on floating surfaces only (navigation/control layer).
struct ChorusGlassSurface: ViewModifier {
    let cornerRadius: CGFloat
    let interactive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(.separator, lineWidth: 0.5)
                )
        }
    }
}

extension View {
    /// Applies a Liquid Glass (macOS 26+) or material (macOS 14-25) surface.
    func chorusGlass(cornerRadius: CGFloat = 10, interactive: Bool = false) -> some View {
        modifier(ChorusGlassSurface(cornerRadius: cornerRadius, interactive: interactive))
    }
}

// MARK: - button role → style

/// Role-based button styling. Prominent for the session primary action;
/// secondary/tertiary for supporting controls; ghost for footer-only
/// commands. Wraps the native `.glass / .glassProminent` button styles on
/// macOS 26+ and `.borderedProminent / .bordered / .borderless` elsewhere.
enum ChorusButtonRole {
    case prominent
    case secondary
    case ghost
}

struct ChorusButtonStyle: ViewModifier {
    let role: ChorusButtonRole

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            switch role {
            case .prominent:
                content
                    .buttonStyle(.glassProminent)
                    .controlSize(.regular)
            case .secondary:
                content
                    .buttonStyle(.glass)
                    .controlSize(.regular)
            case .ghost:
                content
                    .buttonStyle(.plain)
            }
        } else {
            switch role {
            case .prominent:
                content
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
            case .secondary:
                content
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
            case .ghost:
                content
                    .buttonStyle(.borderless)
            }
        }
    }
}

extension View {
    func chorusButton(_ role: ChorusButtonRole) -> some View {
        modifier(ChorusButtonStyle(role: role))
    }
}
