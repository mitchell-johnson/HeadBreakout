import AppKit
import SpriteKit
import AVFoundation

/// Headless test harness, active only when launched with `--debug-remote <cmdfile>`.
/// Polls the command file for appended lines:
///   snapshot <path>   render the current scene + overlay views to a PNG
///   key <code>        synthesize keyDown+keyUp with that macOS key code
///   keydown <code>    synthesize keyDown only (for held keys)
///   keyup <code>      synthesize keyUp only
///   quit              terminate the app
/// Snapshots render via SKView.texture(from:) and cacheDisplay, so no
/// Screen Recording permission is needed; key events are injected in-process
/// via NSWindow.sendEvent, so no Accessibility permission is needed.
@MainActor
final class DebugRemote {
    static let shared = DebugRemote()
    private var timer: Timer?
    private var cmdPath = ""
    private var processedLines = 0

    func startIfRequested() {
        guard let idx = CommandLine.arguments.firstIndex(of: "--debug-remote"),
              CommandLine.arguments.count > idx + 1 else { return }
        cmdPath = CommandLine.arguments[idx + 1]
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            Task { @MainActor in DebugRemote.shared.poll() }
        }
    }

    private func poll() {
        guard let text = try? String(contentsOfFile: cmdPath, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard lines.count > processedLines else { return }
        let fresh = lines[processedLines...]
        processedLines = lines.count
        for line in fresh { handle(line) }
    }

    private func handle(_ line: String) {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        guard let cmd = parts.first else { return }
        let arg = parts.count > 1 ? parts[1] : ""
        switch cmd {
        case "snapshot": snapshot(to: arg)
        case "key":      UInt16(arg).map { press($0, down: true); press($0, down: false) }
        case "keydown":  UInt16(arg).map { press($0, down: true) }
        case "keyup":    UInt16(arg).map { press($0, down: false) }
        case "keyscene": UInt16(arg).map { sceneKey($0) }
        case "state":    logState()
        case "start":    startLevel(Int(arg) ?? 1)
        case "startnt":  startLevelNoTransition(Int(arg) ?? 1)
        case "coop":     (currentScene() as? GameScene)?.debugActivateCoop()
        case "calib":    presentCalibrationNoTransition()
        case "unpause":  forceUnpause()
        case "quit":     NSApp.terminate(nil)
        default: break
        }
    }

    private func currentScene() -> SKScene? {
        NSApp.windows.compactMap({ $0.contentView as? SKView }).first?.scene
    }

    private func logState() {
        let skView = NSApp.windows.compactMap({ $0.contentView as? SKView }).first
        let scene = skView?.scene
        let sceneName = scene.map { String(describing: type(of: $0)) } ?? "nil"
        let win = skView?.window
        let occluded = win.map { !$0.occlusionState.contains(.visible) } ?? true
        let auth = AVCaptureDevice.authorizationStatus(for: .video)
        let device = AVCaptureDevice.default(for: .video)?.localizedName ?? "NONE"
        let pose = HeadPose.shared
        let faceAge = pose.lastFaceSeenAt > 0
            ? String(format: "%.1fs", CACurrentMediaTime() - pose.lastFaceSeenAt) : "never"
        log("state: scene=\(sceneName) occluded=\(occluded) viewPaused=\(skView?.isPaused ?? false) "
            + "scenePaused=\(scene?.isPaused ?? false) appActive=\(NSApp.isActive) "
            + "isKey=\(win?.isKeyWindow ?? false) camCtl=\(pose.cameraControlEnabled)")
        log("camera: auth=\(auth.rawValue) (0=notDet 1=restricted 2=denied 3=authorized) "
            + "device=\(device) mode=\(pose.trackingMode) lastFaceSeen=\(faceAge) "
            + "mask=\(pose.personMask != nil) obs=\(pose.latest != nil)")
    }

    private func presentCalibrationNoTransition() {
        guard let skView = NSApp.windows.compactMap({ $0.contentView as? SKView }).first else { return }
        let scene = CalibrationScene(size: Config.sceneSize)
        scene.scaleMode = .aspectFit
        scene.onDone = { (NSApp.delegate as? AppDelegate)?.presentMenu() }
        skView.presentScene(scene)
        log("calib: presented CalibrationScene without transition")
    }

    private func startLevelNoTransition(_ level: Int) {
        guard let skView = NSApp.windows.compactMap({ $0.contentView as? SKView }).first else {
            log("startnt \(level): no SKView"); return
        }
        let scene = GameScene(size: Config.sceneSize, startLevel: level)
        scene.scaleMode = .aspectFit
        scene.onExitToMenu = { (NSApp.delegate as? AppDelegate)?.presentMenu() }
        skView.presentScene(scene)          // no transition: swaps even with rendering paused
        log("startnt \(level): presented GameScene without transition")
    }

    private func forceUnpause() {
        guard let skView = NSApp.windows.compactMap({ $0.contentView as? SKView }).first else { return }
        skView.isPaused = false
        skView.scene?.isPaused = false
        log("unpause: viewPaused=\(skView.isPaused) scenePaused=\(skView.scene?.isPaused ?? false)")
    }

    private func startLevel(_ level: Int) {
        guard let menu = currentScene() as? MenuScene else {
            log("start \(level): current scene is not MenuScene"); return
        }
        menu.onStartLevel?(level)
        log("start \(level): onStartLevel invoked (was set: \(menu.onStartLevel != nil))")
    }

    private func log(_ msg: String) {
        let url = URL(fileURLWithPath: cmdPath + ".log")
        let line = msg + "\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    private func makeEvent(_ code: UInt16, down: Bool, windowNumber: Int) -> NSEvent? {
        NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero,
                         modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: windowNumber, context: nil,
                         characters: "", charactersIgnoringModifiers: "",
                         isARepeat: false, keyCode: code)
    }

    private func press(_ code: UInt16, down: Bool) {
        guard let win = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else {
            log("press \(code) down=\(down): NO WINDOW")
            return
        }
        let fr = win.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        guard let ev = makeEvent(code, down: down, windowNumber: win.windowNumber) else {
            log("press \(code) down=\(down): NSEvent.keyEvent returned nil (isKey=\(win.isKeyWindow) fr=\(fr))")
            return
        }
        win.sendEvent(ev)
        log("press \(code) down=\(down): sent (isKey=\(win.isKeyWindow) fr=\(fr))")
    }

    private func sceneKey(_ code: UInt16) {
        guard let skView = NSApp.windows.compactMap({ $0.contentView as? SKView }).first,
              let scene = skView.scene else { log("keyscene \(code): no scene"); return }
        guard let downEv = makeEvent(code, down: true, windowNumber: skView.window?.windowNumber ?? 0),
              let upEv = makeEvent(code, down: false, windowNumber: skView.window?.windowNumber ?? 0) else {
            log("keyscene \(code): event creation failed"); return
        }
        scene.keyDown(with: downEv)
        scene.keyUp(with: upEv)
        log("keyscene \(code): delivered directly to \(String(describing: type(of: scene))), ev.keyCode=\(downEv.keyCode) ev.type=\(downEv.type.rawValue)")
    }

    private func snapshot(to path: String) {
        guard !path.isEmpty,
              let skView = NSApp.windows.compactMap({ $0.contentView as? SKView }).first,
              let scene = skView.scene,
              let sceneCG = skView.texture(from: scene)?.cgImage() else { return }
        let scale = CGFloat(sceneCG.width) / skView.bounds.width
        guard let ctx = CGContext(data: nil, width: sceneCG.width, height: sceneCG.height,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(sceneCG, in: CGRect(x: 0, y: 0, width: CGFloat(sceneCG.width), height: CGFloat(sceneCG.height)))
        // Overlay non-Metal subviews (camera preview); CG and AppKit share a bottom-left origin here.
        for sub in skView.subviews {
            guard let rep = sub.bitmapImageRepForCachingDisplay(in: sub.bounds) else { continue }
            sub.cacheDisplay(in: sub.bounds, to: rep)
            guard let subCG = rep.cgImage else { continue }
            ctx.draw(subCG, in: CGRect(x: sub.frame.origin.x * scale, y: sub.frame.origin.y * scale,
                                       width: sub.frame.width * scale, height: sub.frame.height * scale))
        }
        guard let outCG = ctx.makeImage() else { return }
        let outRep = NSBitmapImageRep(cgImage: outCG)
        try? outRep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: path))
    }
}
