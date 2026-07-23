import AppKit
import SpriteKit
import AVFoundation
import HeadBreakoutCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var skView: SKView?
    private var engine: FaceTrackingEngine?
    private var preview: CameraPreviewView?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenuBar()                                   // App menu: About, Hide, Quit ⌘Q
        let size = Config.sceneSize                      // 1024×768
        let skView = SKView(frame: CGRect(origin: .zero, size: size))
        skView.preferredFramesPerSecond = 120            // ProMotion-aware; falls back to 60
        let win = NSWindow(contentRect: skView.frame,
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.title = "HeadBreakout"
        // Fullscreen & resize: the scene stays 1024×768 logical and aspectFit
        // letterboxes; windowed resizing is held to 4:3 so bars only appear
        // in fullscreen.
        win.collectionBehavior.insert(.fullScreenPrimary)
        win.contentAspectRatio = NSSize(width: 4, height: 3)
        win.contentMinSize = NSSize(width: 640, height: 480)
        win.contentView = skView
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(skView)                   // REQUIRED or keyDown never reaches the scene
        self.window = win
        self.skView = skView

        let engine = FaceTrackingEngine()
        self.engine = engine
        let preview = CameraPreviewView(frame: Config.previewFrame,  // top-right, 192×144
                                        previewLayer: engine.makePreviewLayer())
        preview.autoresizingMask = [.minXMargin, .minYMargin]        // stay glued top-right on resize
        skView.addSubview(preview)                       // sibling overlay above the Metal content
        self.preview = preview

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            engine.start()
            HeadPose.shared.trackingMode = .camera
        case .notDetermined:
            // The completion runs on an arbitrary queue; capture only the
            // Sendable engine and hop to MainActor for everything else.
            AVCaptureDevice.requestAccess(for: .video) { [engine] granted in
                Task { @MainActor in
                    if granted {
                        engine.start()
                        HeadPose.shared.trackingMode = .camera
                    } else {
                        HeadPose.shared.trackingMode = .keyboardOnly
                    }
                }
            }
        default:
            HeadPose.shared.trackingMode = .keyboardOnly   // denied/restricted
        }
        presentMenu()
        DebugRemote.shared.startIfRequested()
    }

    func presentMenu() {
        let scene = MenuScene(size: Config.sceneSize)
        scene.scaleMode = .aspectFit
        scene.onStartLevel = { [weak self] level in self?.presentGame(level: level) }
        scene.onCalibrate = { [weak self] in self?.presentCalibration() }
        skView?.presentScene(scene, transition: .fade(withDuration: 0.3))
        window.map { _ = $0.makeFirstResponder(skView) } // re-assert after every scene swap
    }

    func presentCalibration() {
        let scene = CalibrationScene(size: Config.sceneSize)
        scene.scaleMode = .aspectFit
        scene.onDone = { [weak self] in self?.presentMenu() }
        skView?.presentScene(scene, transition: .fade(withDuration: 0.3))
        window.map { _ = $0.makeFirstResponder(skView) }
    }

    func presentGame(level: Int) {
        let scene = GameScene(size: Config.sceneSize, startLevel: level)
        scene.scaleMode = .aspectFit
        scene.onExitToMenu = { [weak self] in self?.presentMenu() }
        skView?.presentScene(scene, transition: .fade(withDuration: 0.3))
        window.map { _ = $0.makeFirstResponder(skView) }
    }

    func windowDidResignKey(_ notification: Notification) {
        (skView?.scene as? GameScene)?.requestPause(.windowResigned)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        (skView?.scene as? GameScene)?.windowRegainedKey()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func buildMenuBar() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About HeadBreakout",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide HeadBreakout",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit HeadBreakout",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        let fullScreen = NSMenuItem(title: "Toggle Full Screen",
                                    action: #selector(NSWindow.toggleFullScreen(_:)),
                                    keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.control, .command]
        viewMenu.addItem(fullScreen)
        viewItem.submenu = viewMenu
        NSApp.mainMenu = mainMenu
    }
}
