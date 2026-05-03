// App.swift
//
// Chorus menu-bar app entry point. Phase 0 scaffolds a minimal MenuBarExtra;
// real UI is wired in Phase 5.

import SwiftUI
import os

@main
struct ChorusApp: App {
    private static let bootLog = Logger(subsystem: "so.sync.Chorus", category: "app")

    @StateObject private var sessionController: SessionController = {
        ChorusApp.bootLog.info("Constructing SessionController")
        return SessionController()
    }()

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environmentObject(sessionController)
        } label: {
            Label("Chorus", systemImage: "speaker.wave.2.bubble.left.fill")
        }
        .menuBarExtraStyle(.window)
    }
}
