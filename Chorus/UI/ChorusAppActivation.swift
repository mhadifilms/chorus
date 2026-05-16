// UI/ChorusAppActivation.swift
//
// Activation-policy coordinator.
//
// Chorus is LSUIElement=true in Info.plist — which means at launch it has
// no Dock icon and no application menu bar. We promote to `.regular`
// (normal Mac app behaviour) whenever any app window (Main or Settings)
// is actually on screen, and demote back to `.accessory` when the last
// window closes. The menu-bar extra stays alive through both transitions.
//
// Why not just LSUIElement=false? We want menu-bar-only behaviour when
// the user closes every window — Chorus becomes an unobtrusive background
// helper. When the user opens a real window, it should behave like any
// other Mac app: Dock icon, ⌘Tab reachable, top menu bar, window cycling.

import AppKit

@MainActor
final class ChorusAppActivation {
    static let shared = ChorusAppActivation()
    private init() {}

    private var openWindows = 0

    /// Call from a window root's `.onAppear`.
    func windowDidOpen() {
        openWindows += 1
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Call from a window root's `.onDisappear`.
    func windowDidClose() {
        openWindows = max(0, openWindows - 1)
        if openWindows == 0 {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
