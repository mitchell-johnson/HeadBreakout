import AppKit
import HeadBreakoutCore

if CommandLine.arguments.contains("--self-test") {
    exit(runSelfTest())          // SelfTest.swift; returns 0/1; never touches AppKit/AVFoundation
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)   // real app with Dock icon + key window even if mis-launched
app.activate()
app.run()
