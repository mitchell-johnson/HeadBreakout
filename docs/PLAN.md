# HeadBreakout — Implementation Plan

Native macOS Breakout controlled by your head, via the built-in webcam.
Target environment (verified): Swift 6.2.3, Xcode 26.2 (full Xcode at `/Applications/Xcode.app`), macOS 15.7.4, arm64.

This plan is implementation-ready: every file path, the hard-part code sketches, the packaging script, and a fully non-interactive verification checklist are specified below. The concurrency patterns, package shape, and packaging pipeline in this plan were **compile- and run-validated against the actual toolchain** before being committed to (see Appendix A).

> Note for the implementer: this directory may contain a few stray `Sources/…` stub files from an earlier planning iteration. **This document is the source of truth** — create the tree exactly as §4 specifies and delete anything not listed there.

---

## 1. Decisions

### D1. Head tracking: Apple Vision `VNDetectFaceRectanglesRequest`. SAM 2 evaluated and rejected for this product. (MANDATORY EVALUATION)

**What was evaluated.** Meta's SAM 2 (Segment Anything Model 2) — a promptable real-time video segmentation model — as the person/head-tracking component, per explicit requirement. Sources fetched during planning (2026-07-23):

- Meta product page: https://ai.meta.com/research/sam2/ — confirms: promptable (click/box/mask) segmentation of images and video; per-session streaming memory module tracks the prompted object across frames; open weights + code.
- GitHub repo: https://github.com/facebookresearch/sam2 — SAM 2.1 checkpoints: tiny 38.9M params, small 46M, base_plus 80.8M, large 224.4M. Claimed FPS: 91.2 / 84.8 / 64.1 / 39.5 respectively — **measured on an NVIDIA A100 with CUDA 12.4, PyTorch ≥ 2.5.1, Python ≥ 3.10**. No official MPS/Apple-silicon, ONNX, or Core ML support in the repo. License: Apache 2.0 (checkpoints, demo, training code); optional `cc_torch` GPU component BSD-3-Clause.
- Apple's official Core ML conversions: https://huggingface.co/apple/coreml-sam2.1-tiny (also `coreml-sam2-{tiny,small,large}`) — float16 conversions built for the SAM2 Studio demo app. **Image (single-frame) segmentation only; the video-mode streaming-memory machinery was not part of the conversion.** Third-party reports (e.g. https://github.com/mikeesto/sam2-coreml-python) put single-image inference around seconds, not milliseconds, on M-series laptops.
- Best-known Apple-silicon video-mode numbers: https://github.com/avbiswas/sam2-mlx (MLX-native port, benchmarked on **M2 Max, 32 GB**, 1024×1024 internal resolution, per-frame tracking latency):

  | Model | Weights | PyTorch/MPS | MLX | ≈ FPS (MLX) |
  |---|---|---|---|---|
  | hiera tiny | 172.6 MB | 96.6 ms | 71.3 ms | ~14 |
  | hiera small | 199.7 MB | 112.5 ms | 84.5 ms | ~12 |
  | hiera base+ | 336.4 MB | 203.5 ms | 144.7 ms | ~7 |
  | hiera large | 892.2 MB | 433.0 ms | 341.1 ms | ~3 |

**Analysis against this product's needs.**

1. *Latency (decisive).* The paddle control loop needs measurement→paddle latency well under ~120 ms to feel responsive. Vision face detection runs in-process on ANE/GPU at ~1–5 ms per VGA frame; total motion-to-photon ≈ camera frame interval (33 ms) + detection (~3 ms) + smoothing lag (~30–60 ms) + render (8–16 ms) ≈ **80–115 ms**. The best SAM 2 option on Apple silicon (MLX tiny in a Python sidecar) adds **71 ms of inference alone** (~14 Hz measurement rate) plus frame-export + IPC (~5–15 ms each way) → ≈ **150–250 ms** best case, 500 ms+ for larger variants — visibly laggy for an arcade game, while pegging the GPU (fans, battery, and it competes with SpriteKit rendering).
2. *Runtime on macOS — no good option.* (a) Core ML: Apple's official conversions are image-mode only — the streaming-memory machinery that makes SAM 2 a *tracker* is exactly the part that wasn't converted; we'd be re-prompting per frame at seconds-scale latency. (b) PyTorch/MPS or MLX sidecar: requires shipping/bootstrapping a Python ≥ 3.10 environment (PyTorch wheel ~2 GB, or MLX + `mlx-sam` needing Python 3.14) plus a 150–900 MB checkpoint download, a frame-transport IPC channel (shared memory or local socket), sidecar lifecycle/crash management, and a second codebase. (c) ONNX Runtime: no official export of the video predictor; community image-mode exports have the same "not a tracker" problem.
3. *Prompting is circular.* SAM 2 segments *what you point at*. It cannot find "the player's head" by itself — we would run a face/person detector (i.e. Vision) to generate the seed prompt anyway, then re-detect and re-prompt every time a person enters/leaves frame or the track drifts. Vision alone already completes the task at that point.
4. *Masks don't beat boxes for this control problem.* The paddle consumes exactly one scalar: head-center x. A face bounding box's `midX` *is* that scalar. A person-segmentation mask yields a centroid dominated by torso/shoulders — a *worse* head proxy — and pixel-accurate silhouettes add nothing a paddle can use. The one real advantage of segmentation-based tracking (keeps tracking when the face turns away from the camera) is not worth 20–100× the compute; face-loss is handled with a grace period + graceful pause instead (a requirement anyway).
5. *Multi-person.* Vision returns *all* face boxes every frame, stateless — people entering/leaving mid-game is trivially robust (selection policy in D2). SAM 2 tracks one prompted object per mask slot; each additional person multiplies inference cost and requires explicit prompt management on entry/exit.
6. *Setup friction.* Vision: zero downloads, zero dependencies, works offline, on every Mac this app targets. SAM 2: gigabytes of toolchain + weights before first launch — unacceptable for a small game.
7. *Licensing* (for completeness): Apache 2.0 is permissive and would have been fine — licensing is *not* a reason for rejection.

**Decision: reject SAM 2 for v1 — including the hybrid option.** A "Vision by default, SAM 2 enhanced mode" hybrid was considered and rejected: it inherits all of the sidecar/packaging complexity for a mode that would feel *worse* (higher latency) than the default. Note also that if silhouette tracking is ever wanted, Vision itself offers in-process alternatives (`VNGeneratePersonSegmentationRequest`, `VNDetectHumanRectanglesRequest`, `VNDetectHumanBodyPoseRequest`) — so even the future in which masks matter does not lead to SAM 2 for this app. To keep the door open cheaply, the tracking engine emits a source-agnostic `HeadObservation` struct into a single `HeadPose` model (§5.6) — any future tracker only has to produce `HeadObservation`s; nothing downstream knows Vision exists.

### D2. Multi-person policy: one paddle, controlled by the largest face, with sticky hysteresis

- **One paddle** (no co-op): a single camera + single shared play volume makes per-face paddles a poor experience — the FOV at typical desk distance fits ~2 people marginally, players physically collide, face-to-paddle assignment becomes ambiguous when faces cross or leave (Vision provides no stable per-face identity across frames), and Breakout's lose-a-life rule has no clean two-paddle answer. Co-op is a stretch goal, not scope.
- **Largest face controls** (area of the detected box ≈ nearest person ≈ the person actually sitting down to play). Robustness rules, all implemented in `PrimaryFaceSelector` (§5.5):
  - *Continuity first:* each frame, the primary is the face nearest the previous primary's center (within a normalized gate radius 0.25) — control does not jitter between faces of similar size.
  - *Challenger hysteresis:* a different face takes control only if its box area exceeds 1.35× the current primary's for 45 consecutive frames (~1.5 s) — someone leaning in behind the player cannot steal the paddle by passing close to the camera.
  - *Loss grace:* if the primary vanishes (left frame / turned away), control holds for 0.5 s (blip tolerance), then falls to the largest remaining face; if **zero** faces remain, gameplay auto-pauses after 0.75 s and auto-resumes with a countdown when any face reappears.
- The preview overlay draws the controlling face's box highlighted and other faces dimmed, so it is always visible *who* is driving.

### D3. Camera → paddle coordinate/mirroring policy (spelled out to kill the #1 bug class)

- Capture at 640×480 (`.vga640x480`), ~30 fps — face detection needs no more, and it minimizes Vision cost and latency.
- The **video-data connection is explicitly unmirrored** (`isVideoMirrored = false`); mirroring is done **once, in code**, on Vision's normalized output: `xMirrored = 1 − boundingBox.midX`. In an unmirrored frame, moving your head to *your* left moves your image toward *increasing* x, so the mirror flip makes head-left = paddle-left, as required.
- The **preview layer's own connection is mirrored** (`isVideoMirrored = true`) so the preview reads like a mirror and visually agrees with the paddle. Overlay boxes are computed from the already-code-mirrored rects, so they match the mirrored preview. Vision's coordinate space is normalized with **bottom-left origin**; only y needs care when drawing overlays (§5.8), and `midX` used for control is y-agnostic.

### D4. Smoothing: One Euro filter at measurement rate + exponential approach at render rate

Two stages (both sketched fully in §5.4/§5.9):
1. **One Euro filter** on the 30 Hz measurements (on the video queue): adaptive low-pass — heavy smoothing at low speed (kills jitter when holding still) and light smoothing at high speed (minimal lag on fast dodges). Defaults: `minCutoff 1.2 Hz, beta 0.03, dCutoff 1.0`.
2. **Per-frame exponential approach** in `GameScene.update` (60/120 Hz): `paddle.x += (target − paddle.x) · (1 − e^(−dt/τ))`, τ = 50 ms — frame-rate-independent, and upsamples the 30 Hz signal so the paddle glides instead of stair-stepping.
A plain fixed-α low-pass was rejected: any single α is either jittery when still or laggy when moving; One Euro is the standard HCI answer and is ~30 lines.

### D5. Threading / Swift 6 strict-concurrency architecture (compile-validated)

- **`videoQueue`** (serial `DispatchQueue`, `.userInteractive`): owns *all* of `FaceTrackingEngine`'s mutable state — AVCaptureSession configure/start/stop, sample-buffer callbacks, Vision `perform`, `OneEuroFilter`, `PrimaryFaceSelector`. The class is declared `@unchecked Sendable` with the documented invariant "mutable state is touched only on `videoQueue`".
- **MainActor**: everything else — AppKit, SpriteKit scenes, `HeadPose`, `ProgressStore`, preview overlay.
- **The only boundary crossing** is a small `Sendable` value struct `HeadObservation`, delivered via `Task { @MainActor in HeadPose.shared.ingest(obs) }`. The callback deliberately targets a **MainActor singleton**, never captures a scene/view (non-Sendable captures in `@Sendable` closures are Swift 6 errors), and `ingest` drops out-of-order timestamps.
- **SpriteKit facts confirmed by the toolchain** (macOS 15 SDK / Xcode 26.2): `SKScene` subclasses are MainActor-isolated (inherited from `NSResponder`) — overrides of `didMove/update/keyDown` compile *without* annotations and may touch MainActor state directly; `SKPhysicsContactDelegate` must be conformed to as **`@preconcurrency SKPhysicsContactDelegate`** (SpriteKit invokes it on the main thread during simulation, so this is sound). Top-level code in `main.swift` is MainActor. All of the above built cleanly under Swift 6 language mode on this exact toolchain (Appendix A).

### D6. Packaging: SwiftPM executable + script-assembled `.app` bundle (validated)

`swift build` produces a bare binary; camera access requires the process to live in a bundle whose Info.plist carries `NSCameraUsageDescription` (otherwise TCC aborts the process). So: SwiftPM executable target + `scripts/make_app.sh` that copies the release binary into `dist/HeadBreakout.app/Contents/{MacOS,Info.plist,PkgInfo}` and ad-hoc codesigns. The full pipeline — build, assemble, `codesign --force --sign -`, `plutil -lint`, `codesign --verify --deep --strict`, headless run of the bundled binary — was executed successfully during planning. Launch via `open dist/HeadBreakout.app` so the TCC camera prompt attributes to the game, not the terminal. Bundle id `fyi.johnson.HeadBreakout` is fixed and must never change casually (TCC grants and `UserDefaults` are keyed by it).

### D7. Package shape: core library + thin executable + test target (validated)

`HeadBreakoutCore` (Foundation/CoreGraphics only — filters, selector, levels, scoring, phase enum, persistence) + `HeadBreakout` executable (AppKit/SpriteKit/AVFoundation/Vision) + `HeadBreakoutCoreTests` (Swift Testing; confirmed working headlessly via `swift test` on this toolchain). This sidesteps SwiftPM's executable-import quirks and makes all game *logic* verifiable with no camera, no GUI, no human. The shipped binary additionally has a `--self-test` flag that runs the same core checks before `NSApplication` starts (no window, no TCC) so the *bundled artifact* can be verified in CI too.

### D8. Physics: SpriteKit engine with explicit anti-tunneling and anti-degeneracy guards

SpriteKit's engine + contact delegate, with: `usesPreciseCollisionDetection = true` on the ball, per-frame velocity renormalization (SpriteKit restitution bleeds/gains energy), a minimum-vertical-velocity guard (prevents endless near-horizontal loops), speed cap, and paddle bounce angle derived from hit offset (player aim control). Hand-rolled AABB physics was rejected as more code for no gain at these speeds *given* the guards.

### D9. Persistence: `UserDefaults`, two monotonic keys

`highestUnlockedLevel` (Int, ≥1) and `highScore` (Int), both written at the moment they improve (level clear / score beat) so a crash or force-quit never loses progress. Monotonicity is enforced in the store's setters; the unlock getter is clamped to the level count so stale defaults can never index out of range. Scale does not justify files/CoreData. Testable via `UserDefaults(suiteName:)`.

### D10. Content policy: everything programmatic, zero bundled resources

Bricks/paddle/ball are `SKSpriteNode`(color)/`SKShapeNode`; text is `SKLabelNode` with system fonts; levels are compiled-in ASCII grids (§5.7). No `.sks`, no textures, no asset catalogs → the app-bundle assembly stays a 3-file copy, `Bundle.module` resource-lookup issues cannot exist, and level integrity is unit-testable.

### D11. Fixed 1024×768 scene in a non-resizable window; 6 levels with strictly increasing speed

Fixed geometry removes layout math from v1 (`scaleMode = .aspectFit` still makes it safe if resized later). Six levels (requirement: ≥5) escalate ball speed 300→520 pt/s, brick HP 1→3, density, and introduce indestructible `X` bricks at level 4 (§5.7). The camera preview is a small always-on-top overlay view in the window's top-right corner.

---

## 2. Product summary (scope of v1)

- Breakout: paddle, ball, destructible brick field, score, 3 lives (+1 per 10,000 pts, max 6).
- Paddle x driven by head x from the built-in camera: mirrored, One-Euro-smoothed, gain-mapped; `R` recenters the mapping on your current head position.
- One-or-many people in frame per D2; live 192×144 camera preview (mirrored) with per-face boxes, controlling-face highlight, and a status dot (green = tracking, yellow = multiple faces, orange = keyboard override, red = none).
- Auto-pause when no face for 0.75 s (camera mode only); auto-resume countdown when a face returns.
- Keyboard fallback always available: ←/→ steer (temporarily override head while held + 0.6 s), `C` toggles camera control, and the game silently degrades to keyboard-only when the camera is denied/absent.
- 6 levels, level clear advances and persists unlock; high score persists. Menu with level select of unlocked levels.
- Keys: ←/→ move/select · Space serve/launch · Return confirm · P pause · R recenter head · C camera toggle · Esc to menu · Cmd-Q quit.

---

## 3. Architecture & threading model

```
┌────────────────────────── videoQueue (serial, .userInteractive) ─────────────────────────┐
│ AVCaptureSession (VGA 30fps) → AVCaptureVideoDataOutput callback                         │
│   → VNImageRequestHandler.perform([VNDetectFaceRectanglesRequest])   (~1–5 ms)           │
│   → mirror rects (x' = 1 − maxX)                                                         │
│   → PrimaryFaceSelector (continuity gate · challenger hysteresis · loss grace)           │
│   → OneEuroFilter(midX)                                                                  │
│   → HeadObservation (Sendable value struct)                                              │
└───────────────────────────────┬──────────────────────────────────────────────────────────┘
                                │  Task { @MainActor in HeadPose.shared.ingest(obs) }
┌───────────────────────────────▼──────────────────────── MainActor ───────────────────────┐
│ HeadPose (latest observation + observers)                                                │
│   ├─→ GameScene.update (60/120 Hz): gain-map → exponential approach → paddle.x           │
│   │      staleness check → auto-pause/resume;  keyboard override merge                   │
│   └─→ CameraPreviewView overlay (face boxes + status dot)                                │
│ AVCaptureVideoPreviewLayer (its own mirrored connection; zero-copy hardware path)        │
│ AppDelegate · NSWindow · SKView · MenuScene/GameScene · ProgressStore (UserDefaults)     │
└──────────────────────────────────────────────────────────────────────────────────────────┘
```

Rules the implementer can rely on (all compile-validated, Appendix A):

| Concern | Rule |
|---|---|
| SKScene subclasses | Already MainActor (via NSResponder). No annotation; overrides (`didMove`, `update`, `keyDown`, `mouseDown`) compile as-is; may call MainActor APIs directly. |
| SKPhysicsContactDelegate | Conform as `final class GameScene: SKScene, @preconcurrency SKPhysicsContactDelegate`. |
| Camera engine | `final class FaceTrackingEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable`; ALL mutable state touched only on `videoQueue`; only `Sendable` values escape. |
| Queue→UI handoff | `Task { @MainActor in HeadPose.shared.ingest(obs) }` — target a MainActor **singleton**; never capture scenes/views in `@Sendable` closures. `ingest` ignores stale timestamps (unstructured tasks don't guarantee order). |
| `AVCaptureDevice.requestAccess` completion | Arbitrary queue → hop with `Task { @MainActor in … }`. |
| `main.swift` top-level | MainActor; build `NSApplication` + delegate there. |
| `@MainActor` singletons | `@MainActor final class X { static let shared = X() }` is legal and used for `HeadPose`/`ProgressStore`. |
| `startRunning()` | Blocking — always called on `videoQueue`, never main. |
| Timestamps | `CACurrentMediaTime()` everywhere — same monotonic clock SpriteKit passes to `update(_:)`. |

---

## 4. Project layout (every file)

```
/Users/mitchell/source/HeadBreakout/
├── PLAN.md                                  # this document
├── Package.swift                            # SwiftPM manifest (§6.1)
├── .gitignore                               # .build/, .swiftpm/, dist/, .DS_Store
├── packaging/
│   └── Info.plist                           # full contents in §6.2 (NSCameraUsageDescription!)
├── scripts/
│   ├── make_app.sh                          # build + assemble + codesign dist/HeadBreakout.app (§6.3)
│   └── verify.sh                            # the full non-interactive check suite (§7)
├── Sources/
│   ├── HeadBreakoutCore/                    # platform-free logic; Foundation/CoreGraphics only
│   │   ├── HeadObservation.swift            #   Sendable cross-thread value: mirroredX, faceCount,
│   │   │                                    #   primaryBoxMirrored, allBoxesMirrored, timestamp
│   │   ├── OneEuroFilter.swift              #   struct OneEuroFilter (mutating filter(_:at:), reset) §5.4
│   │   ├── PrimaryFaceSelector.swift        #   struct PrimaryFaceSelector — D2 policy §5.5
│   │   ├── LevelSpec.swift                  #   struct LevelSpec { number, name, ballSpeed, rows },
│   │   │                                    #   destructibleCount, static validate(spec) -> [String]
│   │   ├── LevelLibrary.swift               #   enum LevelLibrary { columns=13, levels: [LevelSpec] } §5.7
│   │   ├── GamePhase.swift                  #   enum GamePhase / PauseReason (Equatable, Sendable) §5.10
│   │   ├── ScoreRules.swift                 #   chip/destroy/clear points, extra-life math §5.11
│   │   └── ProgressStore.swift              #   @MainActor UserDefaults wrapper, monotonic setters §5.11
│   └── HeadBreakout/                        # executable target
│       ├── main.swift                       #   --self-test branch, else NSApplication bootstrap §5.1
│       ├── SelfTest.swift                   #   runSelfTest() -> Int32 — core checks, no GUI/TCC §5.12
│       ├── AppDelegate.swift                #   window, menu bar, SKView, scene swapping, camera auth,
│       │                                    #   preview attach, NSWindowDelegate (pause on resign) §5.2
│       ├── Config.swift                     #   ALL tuning constants (Table §8) + fixed geometry
│       ├── Tracking/
│       │   ├── FaceTrackingEngine.swift     #   AVCapture + Vision on videoQueue; makePreviewLayer() §5.3
│       │   └── HeadPose.swift               #   @MainActor singleton: latest obs + observer registry §5.6
│       ├── UI/
│       │   └── CameraPreviewView.swift      #   192×144 NSView: preview layer, face boxes, status dot §5.8
│       └── Game/
│           ├── PhysicsCategory.swift        #   bit masks (ball/paddle/brick/wall/bottom)
│           ├── MenuScene.swift              #   title, high score, level select, hints §5.13
│           ├── GameScene.swift              #   field build, update loop, paddle merge, phases §5.9–5.10
│           ├── GameScene+Contacts.swift     #   @preconcurrency contact handling: bricks/paddle/bottom
│           ├── BrickNode.swift              #   SKSpriteNode subclass: hp, initialHP, applyHit() -> Bool
│           └── HUDNode.swift                #   score/level/lives labels + banner messages
└── Tests/
    └── HeadBreakoutCoreTests/
        └── CoreLogicTests.swift             # Swift Testing suite (§7 lists the required cases)
```

Build outputs (git-ignored): `.build/` (SwiftPM), `dist/HeadBreakout.app` (assembled bundle).
Per-file key types are annotated above; anything non-obvious is sketched in §5.

---

## 5. Code-level sketches (the hard parts)

Sketches marked **[validated]** compiled and (where applicable) ran on the target toolchain exactly as shown, as part of the planning smoke test (Appendix A). Others are standard SpriteKit/AppKit and follow directly.

### 5.1 `main.swift` — entry point [validated]

```swift
import AppKit
import HeadBreakoutCore

if CommandLine.arguments.contains("--self-test") {
    exit(runSelfTest())          // SelfTest.swift; returns 0/1; never touches AppKit/AVFoundation
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)   // real app with Dock icon + key window even if mis-launched
app.activate(ignoringOtherApps: true)
app.run()
```

### 5.2 `AppDelegate.swift` — window, scenes, camera authorization [core patterns validated]

Responsibilities: build the window + `SKView` + minimal menu bar (App menu with Quit ⌘Q — without it, ⌘Q does nothing); present `MenuScene`; own `FaceTrackingEngine` + `CameraPreviewView` for the whole app lifetime (they span scene changes); request camera permission; window-resign pause.

```swift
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
                           styleMask: [.titled, .closable, .miniaturizable],  // non-resizable (D11)
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.title = "HeadBreakout"
        win.contentView = skView
        win.delegate = self
        win.center(); win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(skView)                   // REQUIRED or keyDown never reaches the scene
        self.window = win; self.skView = skView

        let engine = FaceTrackingEngine()
        self.engine = engine
        let preview = CameraPreviewView(frame: Config.previewFrame,  // top-right, 192×144
                                        previewLayer: engine.makePreviewLayer())
        skView.addSubview(preview)                       // sibling overlay above the Metal content
        self.preview = preview

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:    engine.start(); HeadPose.shared.trackingMode = .camera
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted { self.engine?.start(); HeadPose.shared.trackingMode = .camera }
                    else       { HeadPose.shared.trackingMode = .keyboardOnly }
                }
            }
        default:             HeadPose.shared.trackingMode = .keyboardOnly   // denied/restricted
        }
        presentMenu()
    }

    func presentMenu() {
        let scene = MenuScene(size: Config.sceneSize)
        scene.scaleMode = .aspectFit
        scene.onStartLevel = { [weak self] level in self?.presentGame(level: level) }
        skView?.presentScene(scene, transition: .fade(withDuration: 0.3))
        window.map { _ = $0.makeFirstResponder(skView) } // re-assert after every scene swap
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
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
```

`Config.previewFrame` note: `SKView` uses AppKit's default **non-flipped** coordinates — top-right is `CGRect(x: 1024−192−12, y: 768−144−12, width: 192, height: 144)`.

### 5.3 `FaceTrackingEngine.swift` — AVCapture + Vision pipeline [validated]

```swift
final class FaceTrackingEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    // INVARIANT: every var below is read/written ONLY on videoQueue.
    let captureSession = AVCaptureSession()          // config mutations happen on videoQueue only
    private let videoQueue = DispatchQueue(label: "headbreakout.video", qos: .userInteractive)
    private let faceRequest = VNDetectFaceRectanglesRequest()
    private var xFilter  = OneEuroFilter(minCutoff: Config.oneEuroMinCutoff,
                                         beta: Config.oneEuroBeta, dCutoff: 1.0)
    private var selector = PrimaryFaceSelector()

    func start() { videoQueue.async { [self] in configureAndRun() } }
    func stop()  { videoQueue.async { [self] in if captureSession.isRunning { captureSession.stopRunning() } } }

    private func configureAndRun() {
        guard !captureSession.isRunning else { return }
        captureSession.beginConfiguration()
        captureSession.sessionPreset = .vga640x480                       // D3: VGA is plenty
        guard let device = AVCaptureDevice.default(for: .video),        // built-in cam; external OK too
              let input = try? AVCaptureDeviceInput(device: device),
              captureSession.canAddInput(input)
        else { captureSession.commitConfiguration(); return }            // → app stays keyboard-only
        captureSession.addInput(input)
        if (try? device.lockForConfiguration()) != nil {                 // best-effort 30fps lock
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
            device.unlockForConfiguration()
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings =
            [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true                      // never queue stale frames
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard captureSession.canAddOutput(output) else { captureSession.commitConfiguration(); return }
        captureSession.addOutput(output)
        if let conn = output.connection(with: .video), conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = false                                 // D3: mirror ONCE, in code
        }
        captureSession.commitConfiguration()
        captureSession.startRunning()                                    // blocking → videoQueue only
    }

    @MainActor
    func makePreviewLayer() -> AVCaptureVideoPreviewLayer {
        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.videoGravity = .resizeAspect                               // view is 4:3 → no letterbox
        if let conn = layer.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true                                  // D3: preview looks like a mirror
        }
        return layer
    }

    // videoQueue. ~30 Hz.
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
        try? handler.perform([faceRequest])                              // synchronous, ~1–5 ms
        let faces: [VNFaceObservation] = faceRequest.results ?? []
        let now = CACurrentMediaTime()

        // Vision boundingBox: normalized [0,1]², BOTTOM-LEFT origin, unmirrored image space.
        // Horizontal mirror: x' = 1 − maxX (y untouched).
        let mirrored = faces.map { f -> CGRect in
            let b = f.boundingBox
            return CGRect(x: 1 - b.maxX, y: b.minY, width: b.width, height: b.height)
        }
        let primaryIdx = selector.selectPrimary(boxes: mirrored, now: now)

        let obs: HeadObservation
        if let i = primaryIdx {
            let sx = xFilter.filter(Double(mirrored[i].midX), at: now)
            obs = HeadObservation(mirroredX: sx, faceCount: mirrored.count,
                                  primaryBoxMirrored: mirrored[i],
                                  allBoxesMirrored: mirrored, timestamp: now)
        } else {
            xFilter.reset()                                              // no lerp-from-stale on reacquire
            // No primary (empty frame, or D2 loss grace with other faces still
            // present): primaryBoxMirrored == .zero is the sentinel
            // (obs.hasPrimary == false); mirroredX = 0.5 is a placeholder that
            // consumers must not treat as a head position.
            obs = HeadObservation(mirroredX: 0.5, faceCount: mirrored.count,
                                  primaryBoxMirrored: .zero,
                                  allBoxesMirrored: mirrored, timestamp: now)
        }
        Task { @MainActor in HeadPose.shared.ingest(obs) }               // D5 boundary
    }
}
```

### 5.4 `OneEuroFilter.swift` [validated, unit-tested]

```swift
public struct OneEuroFilter {
    public var minCutoff: Double, beta: Double, dCutoff: Double
    private var xPrev: Double?; private var dxPrev = 0.0; private var tPrev: TimeInterval?

    public init(minCutoff: Double = 1.2, beta: Double = 0.03, dCutoff: Double = 1.0) { … }

    private func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * .pi * cutoff); return 1.0 / (1.0 + tau / dt)
    }
    public mutating func filter(_ x: Double, at t: TimeInterval) -> Double {
        guard let xp = xPrev, let tp = tPrev, t > tp else { xPrev = x; tPrev = t; return x }
        let dt = t - tp
        let dx = (x - xp) / dt
        let aD = alpha(cutoff: dCutoff, dt: dt)
        let dxHat = aD * dx + (1 - aD) * dxPrev              // smoothed derivative
        let cutoff = minCutoff + beta * abs(dxHat)           // speed-adaptive cutoff
        let a = alpha(cutoff: cutoff, dt: dt)
        let xHat = a * x + (1 - a) * xp
        xPrev = xHat; dxPrev = dxHat; tPrev = t
        return xHat
    }
    public mutating func reset() { xPrev = nil; dxPrev = 0; tPrev = nil }
}
```

Tuning: raise `beta` if fast head moves feel laggy; lower `minCutoff` if the idle paddle trembles.

### 5.5 `PrimaryFaceSelector.swift` — D2 policy [validated, unit-tested]

```swift
public struct PrimaryFaceSelector {
    public var gateRadius = 0.25                 // normalized distance for identity continuity
    public var challengerAreaRatio = 1.35        // how much bigger a challenger must be…
    public var challengerFramesToSwitch = 45     // …for this many consecutive frames (~1.5 s @30fps)
    public var lostGrace: TimeInterval = 0.5     // hold control through brief detection dropouts

    private var primaryCenter: CGPoint?; private var challengerFrames = 0
    private var lastSeen: TimeInterval = 0

    /// `boxes` in any consistent normalized space (we pass mirrored rects). Returns primary index or nil.
    public mutating func selectPrimary(boxes: [CGRect], now: TimeInterval) -> Int? {
        guard !boxes.isEmpty else {
            if primaryCenter != nil, now - lastSeen > lostGrace { primaryCenter = nil; challengerFrames = 0 }
            return nil
        }
        func area(_ r: CGRect) -> Double { Double(r.width * r.height) }
        let largestIdx = boxes.indices.max(by: { area(boxes[$0]) < area(boxes[$1]) })!
        guard let pc = primaryCenter else { adopt(boxes[largestIdx], now: now); return largestIdx }

        let continuation = boxes.indices                                  // nearest within gate
            .map { (i: $0, d: hypot(Double(boxes[$0].midX - pc.x), Double(boxes[$0].midY - pc.y))) }
            .filter { $0.d < gateRadius }.min(by: { $0.d < $1.d })?.i
        guard let cont = continuation else {
            if now - lastSeen > lostGrace { adopt(boxes[largestIdx], now: now); return largestIdx }
            return nil                                                    // momentary loss: hold
        }
        if largestIdx != cont, area(boxes[largestIdx]) > challengerAreaRatio * area(boxes[cont]) {
            challengerFrames += 1
            if challengerFrames >= challengerFramesToSwitch { adopt(boxes[largestIdx], now: now); return largestIdx }
        } else { challengerFrames = 0 }
        adopt(boxes[cont], now: now); return cont
    }
    private mutating func adopt(_ box: CGRect, now: TimeInterval) {
        primaryCenter = CGPoint(x: box.midX, y: box.midY); lastSeen = now
    }
}
```

### 5.6 `HeadPose.swift` — the MainActor rendezvous [validated]

```swift
public enum TrackingMode: Sendable { case camera, keyboardOnly }

@MainActor
final class HeadPose {
    static let shared = HeadPose()
    private(set) var latest: HeadObservation?
    var trackingMode: TrackingMode = .keyboardOnly
    private var observers: [UUID: (HeadObservation) -> Void] = [:]

    func ingest(_ obs: HeadObservation) {
        if let cur = latest, obs.timestamp <= cur.timestamp { return }   // unordered Task delivery guard
        latest = obs
        for cb in observers.values { cb(obs) }                            // preview overlay subscribes
    }
    /// True when camera mode is on but no face has been seen recently (drives auto-pause).
    func isFaceLost(now: TimeInterval, grace: TimeInterval) -> Bool {
        guard trackingMode == .camera else { return false }
        guard let l = latest else { return true }
        return l.faceCount == 0 ? (now - l.timestamp) > grace : false
    }
    func addObserver(_ cb: @escaping (HeadObservation) -> Void) -> UUID { let id = UUID(); observers[id] = cb; return id }
    func removeObserver(_ id: UUID) { observers[id] = nil }
}
```

Wait — `isFaceLost` subtlety: when faces disappear, the engine still emits observations with `faceCount == 0` at 30 Hz, each with a fresh timestamp. The staleness test must therefore be "time since the last observation **with `faceCount > 0`**". Track that explicitly:

```swift
    private(set) var lastFaceSeenAt: TimeInterval = 0
    func ingest(_ obs: HeadObservation) {
        …
        if obs.faceCount > 0 { lastFaceSeenAt = obs.timestamp }
    }
    func isFaceLost(now: TimeInterval, grace: TimeInterval) -> Bool {
        trackingMode == .camera && (now - lastFaceSeenAt) > grace        // also true before first face
    }
```

This is the seam from D1: any future tracking source (SAM 2 sidecar, body pose, gamepad tilt…) only needs to `ingest` `HeadObservation`s.

### 5.7 Levels — `LevelSpec.swift` / `LevelLibrary.swift` [validated shape, unit-tested]

Cell legend: `.` empty · `1`/`2`/`3` brick with that many hit points · `X` indestructible (not counted toward level clear). Grid is 13 columns; 1–8 rows. Colors by *current* HP: 3 `#FF5D73`, 2 `#FFB347`, 1 `#4ECDC4`, X `#6B7280`.

```swift
public struct LevelSpec: Sendable {
    public let number: Int; public let name: String
    public let ballSpeed: Double            // points/second
    public let rows: [String]
    public var destructibleCount: Int { rows.joined().filter { "123".contains($0) }.count }
    /// Returns human-readable problems; empty == valid. Used by tests AND --self-test.
    public static func validate(_ s: LevelSpec) -> [String] { /* width==13, charset ".123X", destructible>0 */ }
}
```

The complete library (speeds strictly increasing; density/HP escalate; every row exactly 13 chars):

```swift
public enum LevelLibrary {
    public static let columns = 13
    public static let levels: [LevelSpec] = [
        LevelSpec(number: 1, name: "Warm-Up", ballSpeed: 300, rows: [
            "1111111111111",
            "1111111111111",
            "1111111111111",
            "1111111111111",
        ]),
        LevelSpec(number: 2, name: "Checkerboard", ballSpeed: 340, rows: [
            "1.1.1.1.1.1.1",
            ".1.1.1.1.1.1.",
            "1.1.1.1.1.1.1",
            ".1.1.1.1.1.1.",
            "2.2.2.2.2.2.2",
        ]),
        LevelSpec(number: 3, name: "Fortress", ballSpeed: 380, rows: [
            "3222222222223",
            "2111111111112",
            "2111111111112",
            "2111111111112",
            "3222222222223",
        ]),
        LevelSpec(number: 4, name: "Bunkers", ballSpeed: 430, rows: [   // X debuts
            "1111111111111",
            "2222222222222",
            "..X..X.X..X..",
            "3333333333333",
            "..X..X.X..X..",
            "2222222222222",
        ]),
        LevelSpec(number: 5, name: "The Vault", ballSpeed: 470, rows: [
            "3333333333333",
            "3222222222223",
            "3211111111123",
            "3211111111123",
            "3222222222223",
            "3333333333333",
        ]),
        LevelSpec(number: 6, name: "Gauntlet", ballSpeed: 520, rows: [
            "X33.33333.33X",
            "2222222222222",
            "33X3.333.3X33",
            "2222222222222",
            "X33.33333.33X",
            "1111111111111",
        ]),
    ]
}
```

Field geometry (scene 1024×768): brick 70×24, gaps 4; row width 13·70 + 12·4 = 958 → left margin 33. Row *i* (top-first) center y = 690 − 28·i. HUD strip occupies y ∈ [728, 768]. Paddle 120×16 at y = 48; ball radius 8; bottom-loss sensor edge at y = 2.

### 5.8 `CameraPreviewView.swift` — preview + tracking indicator

192×144 `NSView` (`wantsLayer = true`), top-right. Sublayers: the engine's `AVCaptureVideoPreviewLayer` (mirrored, §5.3), a `CAShapeLayer` for face boxes, a border, an 8 pt status dot, and a "KEYS" text badge for keyboard-only mode. Subscribes to `HeadPose.addObserver` on init (MainActor); on each observation rebuilds the shape path:

```swift
// obs.allBoxesMirrored / primaryBoxMirrored are normalized, bottom-left origin, MIRRORED —
// exactly matching the mirrored preview layer. View is 4:3 like the VGA feed → linear map:
func viewRect(_ b: CGRect) -> CGRect {          // macOS layers in a non-flipped view: bottom-left origin
    CGRect(x: b.minX * bounds.width,  y: b.minY * bounds.height,
           width: b.width * bounds.width, height: b.height * bounds.height)
}
// Primary box: solid 2pt stroke (green); other faces: 1pt dimmed stroke.
// If boxes render upside-down on first run, the one-line fix is y: (1 − b.maxY) * bounds.height.
```

Status dot (set from the same observer + `trackingMode`): green = 1 face tracked · yellow = several faces, largest is driving (show "N faces") · orange = keyboard override active · red = no face (game shows its pause overlay). Skip path rebuilding while `window?.occlusionState` lacks `.visible` — free CPU.

Latency note: the preview itself is `AVCaptureVideoPreviewLayer` — a zero-copy hardware path; never render preview frames via per-frame `CGImage` conversion.

### 5.9 `GameScene.swift` — field, physics, the update loop

**Node tree:** `scene → gameLayer (bricks, paddle, ball, walls) + hud (HUDNode) + overlay (SKNode for intro/pause/clear/gameover panels)`. Pausing sets `gameLayer.isPaused = true` and `physicsWorld.speed = 0` (velocity is preserved; additionally capture `ball.physicsBody!.velocity` at pause and restore on resume as belt-and-braces).

**Physics config** (`PhysicsCategory`: ball 1<<0, paddle 1<<1, brick 1<<2, wall 1<<3, bottom 1<<4):

```swift
physicsWorld.gravity = .zero
// Walls: three explicit SKPhysicsBody(edgeFrom:to:) segments (left, top, right), category .wall.
// Bottom sensor: edge from (0,2)-(1024,2), category .bottom — ball COLLIDES with walls but only
// CONTACTS the bottom (not in ball.collisionBitMask) so it passes through and triggers life loss.
ball.physicsBody = {
    let b = SKPhysicsBody(circleOfRadius: 8)
    b.friction = 0; b.restitution = 1.0; b.linearDamping = 0; b.angularDamping = 0
    b.allowsRotation = false
    b.usesPreciseCollisionDetection = true     // D8: anti-tunneling
    b.categoryBitMask = PhysicsCategory.ball
    b.contactTestBitMask = PhysicsCategory.paddle | PhysicsCategory.brick | PhysicsCategory.bottom
    b.collisionBitMask  = PhysicsCategory.paddle | PhysicsCategory.brick | PhysicsCategory.wall
    return b
}()
paddle.physicsBody = SKPhysicsBody(rectangleOf: paddle.size)   // isDynamic = false (kinematic)
brick.physicsBody  = SKPhysicsBody(rectangleOf: brick.size)    // isDynamic = false
```

**The update loop** — head/keyboard merge, smoothing stage 2, pause logic, ball guards:

```swift
override func update(_ currentTime: TimeInterval) {
    let dt = min(max(currentTime - (lastUpdate ?? currentTime), 0), 1.0 / 30.0)   // clamp hitches
    lastUpdate = currentTime

    // ---- auto-pause / auto-resume on face presence (camera mode only) ----
    if case .playing = phase {
        if HeadPose.shared.isFaceLost(now: currentTime, grace: Config.faceLostGrace /* 0.75 */) {
            requestPause(.faceLost)
        }
    } else if case .paused(.faceLost) = phase {
        if let o = HeadPose.shared.latest, o.faceCount > 0, resumeCountdown == nil {
            resumeCountdown = Config.resumeCountdown        // 1.0 s "3·2·1" overlay, then resume()
        }
    }
    tickTimers(dt)                                          // serve/intro/clear timers, resume countdown

    // ---- paddle target: keyboard override wins while held (+0.6 s), else head ----
    var targetX = paddle.position.x
    if keyboardActive(now: currentTime) {                   // arrows held or released < 0.6 s ago
        keyboardX += keyDirection * Config.keyboardSpeed * dt      // 900 pt/s
        targetX = keyboardX
    } else if HeadPose.shared.trackingMode == .camera,
              let obs = HeadPose.shared.latest, obs.hasPrimary {
        // hasPrimary, NOT faceCount > 0: during the D2 loss grace the engine
        // emits mirroredX = 0.5 with primaryBoxMirrored == .zero while other
        // faces remain — control must hold, not lurch toward center.
        // gain-map mirrored head x around calibrated center (R key sets mappingCenter = obs.mirroredX):
        let u = min(max(0.5 + (obs.mirroredX - mappingCenter) * Config.headGain /* 2.2 */, 0), 1)
        targetX = Config.arenaMinX + paddle.size.width/2 + CGFloat(u) * (Config.arenaWidth - paddle.size.width)
        keyboardX = targetX                                 // keep fallback continuous with head position
    }
    // ---- smoothing stage 2 (D4): exponential approach at render rate ----
    if phase.movesPaddle {                                  // serving/playing
        let k = 1 - exp(-dt / Config.paddleTau /* 0.050 */)
        paddle.position.x += (clampToArena(targetX) - paddle.position.x) * k
        if case .serving = phase { ball.position = CGPoint(x: paddle.position.x, y: paddle.position.y + 20) }
    }

    // ---- ball guards (D8), only while playing ----
    if case .playing = phase, let body = ball.physicsBody {
        let v = body.velocity; let speed = hypot(v.dx, v.dy)
        let want = CGFloat(level.ballSpeed) * speedFactor   // speedFactor: +1.5 %/paddle hit, cap 1.25
        if speed > 1 {
            var nv = CGVector(dx: v.dx / speed * want, dy: v.dy / speed * want)   // renormalize energy
            let minVy = 0.18 * want                          // kill near-horizontal shuttling
            if abs(nv.dy) < minVy {
                nv.dy = (nv.dy < 0 ? -minVy : minVy)
                let s = hypot(nv.dx, nv.dy); nv = CGVector(dx: nv.dx / s * want, dy: nv.dy / s * want)
            }
            body.velocity = nv
        }
    }
}
```

**Serving:** ball glued above paddle; launches on Space or automatically after 1.5 s; launch angle alternates 90° ± 20° each serve. **Paddle bounce (in `GameScene+Contacts.swift`):** `offset = clamp((ball.x − paddle.x) / (paddle.width/2), −1, 1)`; new direction angle = `90° − offset·60°` from +x axis, `dy` forced upward; speed = current `want`. This is the player's aim mechanic. **Brick contact:** `BrickNode.applyHit()` decrements hp, recolors, returns `died`; on death remove node, add `ScoreRules.destructionPoints`, decrement `destructibleRemaining`, check level clear; on chip add `chipPoints`. `X` bricks have no hp and just bounce.

### 5.10 State machine — `GamePhase` + transitions

```swift
public enum PauseReason: Equatable, Sendable { case user, faceLost, windowResigned }
public enum GamePhase: Equatable, Sendable {
    case menu                      // MenuScene is presented
    case levelIntro(level: Int)    // overlay "Level N — name", 1.2 s
    case serving                   // ball glued to paddle; paddle live
    case playing
    case paused(PauseReason)       // gameLayer.isPaused + physicsWorld.speed = 0
    case levelClear                // overlay + bonus, 2.5 s or key
    case gameOver(won: Bool, newHighScore: Bool)
}
```

| From | Event | To | Side effects |
|---|---|---|---|
| menu | Return on unlocked level n | levelIntro(n) | `presentGame`; score 0, lives 3 |
| levelIntro(n) | 1.2 s elapsed | serving | build field for n |
| serving | Space or 1.5 s | playing | launch ball |
| serving/playing | P pressed | paused(.user) | freeze |
| playing | no face > 0.75 s (camera mode) | paused(.faceLost) | freeze + "Face lost — step back into frame" |
| serving/playing | window resigns key | paused(.windowResigned) | freeze |
| paused(.user/.windowResigned) | P / Return | prior phase | 1.0 s countdown overlay, then unfreeze |
| paused(.faceLost) | face reacquired | prior phase | auto 1.0 s countdown; any arrow key ⇒ keyboard override + resume |
| playing | last destructible brick dies | levelClear | +500; `ProgressStore.highestUnlockedLevel = n+1` **immediately** |
| levelClear (n < 6) | 2.5 s or key | levelIntro(n+1) | keep score/lives; rebuild field |
| levelClear (n == 6) | — | gameOver(won: true, …) | persist high score |
| playing | ball hits bottom, lives > 1 | serving | lives −1 |
| playing | ball hits bottom, lives == 1 | gameOver(won: false, …) | lives 0; persist high score |
| gameOver | Return | menu | `onExitToMenu()` |
| any gameplay phase | Esc | menu | abandon run (progress/high score already persisted) |

Rules: `requestPause(_:)` is a no-op unless phase is `serving`/`playing` (reasons never stack; it stores the phase to resume to); `.faceLost` cannot fire when `trackingMode == .keyboardOnly` or while camera control is toggled off with `C`.

### 5.11 Persistence + scoring — `ProgressStore.swift` [validated, unit-tested], `ScoreRules.swift`

```swift
@MainActor
public final class ProgressStore {
    public static let shared = ProgressStore(defaults: .standard)
    public init(defaults: UserDefaults) { self.defaults = defaults }     // injectable for tests
    private let defaults: UserDefaults

    public var highestUnlockedLevel: Int {   // keys: "highestUnlockedLevel", "highScore"
        get { min(max(1, defaults.integer(forKey: "highestUnlockedLevel")), LevelLibrary.levels.count) }
        set { defaults.set(max(newValue, highestUnlockedLevel), forKey: "highestUnlockedLevel") } // monotonic
    }
    public var highScore: Int {
        get { defaults.integer(forKey: "highScore") }
        set { if newValue > highScore { defaults.set(newValue, forKey: "highScore") } }           // monotonic
    }
}

public enum ScoreRules {
    public static let chipPoints = 10                                  // brick survives the hit
    public static func destructionPoints(initialHP: Int) -> Int { 40 * initialHP }
    public static let levelClearBonus = 500
    public static let extraLifeEvery = 10_000, startingLives = 3, maxLives = 6
    public static func extraLives(oldScore: Int, newScore: Int) -> Int {
        newScore / extraLifeEvery - oldScore / extraLifeEvery          // count thresholds crossed
    }
}
```

Write-on-improve: `highestUnlockedLevel` at the instant of level clear; `highScore` the moment the live score first exceeds it (cheap, crash-proof, and lets the HUD show "NEW HIGH" live). `UserDefaults` persists across restarts keyed by the bundle id — another reason `CFBundleIdentifier` stays fixed (D6).

### 5.12 `SelfTest.swift` — headless verification inside the shipped binary [validated]

`runSelfTest() -> Int32`, called before any AppKit/AVFoundation object exists (no window, no TCC): validates every `LevelSpec` (via `LevelSpec.validate`), asserts ≥ 5 levels with strictly increasing `ballSpeed`, runs the One Euro convergence check, the selector stick-then-switch scenario, `ScoreRules.extraLives` cases, and a `ProgressStore` round-trip on a throwaway `UserDefaults(suiteName:)` (removed afterwards). Prints `SELFTEST PASS` / detailed failures; exit code 0/1.

### 5.13 `MenuScene.swift`

Title, "High score: N", control hints, and a level-select row `[1][2][3][4][5][6]` — unlocked levels bright, locked dim with a lock glyph; ←/→ moves selection among unlocked (from `ProgressStore.shared.highestUnlockedLevel`), Return fires `onStartLevel(selected)`. The camera preview overlay (window-level, §5.2) is visible here too, so players confirm tracking before starting. If `trackingMode == .keyboardOnly`, show a one-line banner: "Camera off — keyboard mode. Grant camera access in System Settings → Privacy & Security to head-steer."

---

## 6. Packaging

### 6.1 `Package.swift` [validated verbatim]

```swift
// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "HeadBreakout",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "HeadBreakoutCore"),
        .executableTarget(name: "HeadBreakout", dependencies: ["HeadBreakoutCore"]),
        .testTarget(name: "HeadBreakoutCoreTests", dependencies: ["HeadBreakoutCore"]),
    ]
)
```

Tools-version 6.0 ⇒ Swift 6 language mode ⇒ strict concurrency is ON (that is what §3/§5 were validated against). System frameworks (AppKit/SpriteKit/AVFoundation/Vision) auto-link via `import`; no `linkedFramework` settings needed (confirmed). The built binary lands at `.build/<config>/HeadBreakout`.

### 6.2 `packaging/Info.plist` — full contents [validated: lints, key readable, bundle launches self-test]

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>HeadBreakout</string>
	<key>CFBundleIdentifier</key>
	<string>fyi.johnson.HeadBreakout</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>HeadBreakout</string>
	<key>CFBundleDisplayName</key>
	<string>HeadBreakout</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.arcade-games</string>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSCameraUsageDescription</key>
	<string>HeadBreakout tracks your head position with the camera so you can steer the paddle. Video is processed on-device and never stored or transmitted.</string>
</dict>
</plist>
```

### 6.3 `scripts/make_app.sh` [pipeline validated]

```bash
#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG"

BIN=".build/$CONFIG/HeadBreakout"
APP="dist/HeadBreakout.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/HeadBreakout"
cp packaging/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ad-hoc by default; set SIGN_ID="Developer ID Application: …" for a stable TCC identity.
codesign --force --sign "${SIGN_ID:--}" "$APP"

echo "Assembled $APP"
echo "Launch with: open $APP"
```

`chmod +x scripts/*.sh` at creation. Launch notes: **use `open dist/HeadBreakout.app`** — the camera permission prompt then names HeadBreakout. Direct-executing `…/Contents/MacOS/HeadBreakout` also works (the bundle is inferred from the executable path, so no TCC abort) but the prompt may attribute to the invoking terminal; fine for `--self-test`, not for play. Reset permission state during testing with `tccutil reset Camera fyi.johnson.HeadBreakout`.

---

## 7. Build & verification checklist (zero human interaction)

`scripts/verify.sh` — the whole list, in order, `set -euo pipefail`; every step below was executed successfully against the planning smoke slice:

```bash
#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
echo "==> 1/8 swift build (debug, Swift 6 strict concurrency)"
swift build
echo "==> 2/8 swift test (core logic, headless)"
swift test
echo "==> 3/8 assemble app bundle (release)"
scripts/make_app.sh
APP="dist/HeadBreakout.app"
echo "==> 4/8 executable present and executable"
test -x "$APP/Contents/MacOS/HeadBreakout"
echo "==> 5/8 Info.plist lints"
plutil -lint "$APP/Contents/Info.plist"
echo "==> 6/8 NSCameraUsageDescription present and non-empty"
KEY="$(/usr/libexec/PlistBuddy -c 'Print :NSCameraUsageDescription' "$APP/Contents/Info.plist")"
test -n "$KEY"
echo "==> 7/8 code signature verifies"
codesign --verify --deep --strict "$APP"
echo "==> 8/8 bundled binary headless self-test (no GUI, no camera, no TCC)"
"$APP/Contents/MacOS/HeadBreakout" --self-test
echo "ALL CHECKS PASSED"
```

Required `swift test` cases (`Tests/HeadBreakoutCoreTests/CoreLogicTests.swift`, Swift Testing — `import Testing`, `@Test`, `#expect`; the four starred ones already ran green during planning):

| Test | Asserts |
|---|---|
| `levelsAreWellFormed` ★ | ≥ 5 levels; every row exactly 13 chars of `.123X`; every level has destructible bricks; `ballSpeed` strictly increasing |
| `oneEuroConvergesToConstantInput` ★ | constant input converges within 1 % in 4 s of 30 Hz samples; step response settles; no NaNs on repeated timestamps |
| `primarySelectorSticksThenSwitches` ★ | continuity beats size; challenger takes over only after sustained dominance; loss grace then fallback; empty-frame → nil |
| `progressStoreRoundTrips` ★ (`@MainActor`) | fresh store over the same suite (simulated restart) reads back values; monotonicity (cannot lower unlock or high score); unlock clamped to level count |
| `scoreRulesExtraLives` | 9 990→10 010 crosses one threshold; 0→25 000 crosses two; no double-award |
| `paddleMappingClamps` | gain-mapping math clamps to [0,1] at extreme head positions and after recenter |

Manual (only) smoke items, listed for completeness — not part of `verify.sh`: `open dist/HeadBreakout.app`, grant camera, confirm mirror-correct paddle + preview boxes, keyboard override, face-loss pause/resume, quit/relaunch shows persisted unlock + high score.

---

## 8. Tuning constants (all live in `Config.swift`)

| Constant | Default | Meaning |
|---|---|---|
| `sceneSize` | 1024×768 | fixed scene/window content size |
| `oneEuroMinCutoff` / `oneEuroBeta` | 1.2 Hz / 0.03 | stage-1 smoothing (jitter vs lag trade-off) |
| `paddleTau` | 0.050 s | stage-2 exponential approach time constant |
| `headGain` | 2.2 | head-motion → paddle-travel amplification |
| `faceLostGrace` | 0.75 s | zero-face time before auto-pause |
| `resumeCountdown` | 1.0 s | countdown after reacquire/unpause |
| `keyboardSpeed` | 900 pt/s | arrow-key paddle speed |
| `keyboardOverrideHold` | 0.6 s | keyboard wins for this long after key release |
| `serveDelay` / `introDelay` / `clearDelay` | 1.5 / 1.2 / 2.5 s | phase timers |
| `paddleSize` / `ballRadius` | 120×16 / 8 | geometry |
| `speedUpPerPaddleHit` / cap | +1.5 % / ×1.25 | within-level pacing |
| `minVerticalVelocityFraction` | 0.18 | anti-horizontal-lock guard |
| selector: gate / ratio / frames / grace | 0.25 / 1.35 / 45 / 0.5 s | D2 policy knobs |
| `previewSize` | 192×144 | camera preview view |

Stretch goals (explicitly out of v1): co-op second paddle, power-ups, sound, resizable/fullscreen window, Game Center.

---

## 9. Risks & mitigations

| # | Risk | Mitigation |
|---|---|---|
| 1 | **TCC re-prompts after every rebuild** — ad-hoc signatures have no stable identity, so macOS may treat each rebuilt app as new. | Accepted for dev (one keypress); stable bundle id helps; `SIGN_ID` env in `make_app.sh` accepts a real Developer ID for a sticky grant; `tccutil reset Camera fyi.johnson.HeadBreakout` documented for clean-slate testing. |
| 2 | **Ball tunneling / energy drift at high level speeds** (SpriteKit). | `usesPreciseCollisionDetection`, per-frame velocity renormalization, speed cap ×1.25, min-vertical-velocity guard (§5.9). Speeds ≤ 520·1.25 pt/s with an r=8 ball are well within precise-collision range at 60 fps. |
| 3 | **SDK concurrency-annotation drift** across future Xcode versions breaking §3 patterns. | Patterns are centralized (engine, HeadPose, two conformance sites) and validated on the exact current toolchain; if a future SDK isolates `SKPhysicsContactDelegate`, `@preconcurrency` becomes a removable warning, not a redesign. |
| 4 | **Control feel wrong for some users/lighting** (jitter, lag, insufficient range). | All feel parameters in one `Config.swift` table (§8); `R` recenter; gain covers small head motion; One Euro handles the jitter/lag trade-off adaptively; keyboard always available. |
| 5 | **Face detection dropouts** (fast motion blur, extreme profile, backlight). | 0.5 s selector grace holds control; 0.75 s zero-face grace before pause; filter reset on reacquire prevents paddle lurch; pause is graceful with auto-resume countdown. |
| 6 | **No camera / camera in use / permission denied.** | Session config fails soft → `trackingMode = .keyboardOnly`; no face-lost pauses in that mode; banner explains how to enable; game fully playable by keyboard (also the accessibility/testing story). |
| 7 | **Keyboard events not reaching the scene** (classic SpriteKit-on-macOS trap). | `window.makeFirstResponder(skView)` at launch **and after every `presentScene`** (§5.2); scene overrides `keyDown` (validated). Menu bar built programmatically so ⌘Q works. |
| 8 | **Preview overlay coordinate flip confusion.** | Coordinate contract documented at each hop (§5.3, §5.8); worst case is a one-line y-flip fix, flagged in the sketch. The control path (`midX`) is immune to y-space mistakes. |
| 9 | **Per-frame `Task { @MainActor }` ordering/overhead.** | `HeadPose.ingest` drops observations with non-increasing timestamps (§5.6); at 30 Hz the hop cost is negligible. |
| 10 | **UserDefaults writes lost on force-quit.** | Write-on-improve semantics (§5.11): values are persisted the moment they change; no save-on-exit dependency. |

Privacy note (product posture, reflected in the usage string): frames never leave the process; nothing is recorded; only normalized face rectangles exist past the capture callback.

---

## Appendix A — Toolchain validation evidence (planning smoke test)

A vertical-slice package mirroring §6.1's exact shape was built in a scratch directory against Swift 6.2.3 / Xcode 26.2 / macOS 15.7.4 (arm64) before this plan was finalized:

1. `swift build` (debug): **clean under Swift 6 strict concurrency** — including, verbatim: the `@unchecked Sendable` capture engine with `AVCaptureVideoDataOutputSampleBufferDelegate` + Vision on `videoQueue`; the `Task { @MainActor in HeadPose.shared.ingest(obs) }` handoff; an un-annotated `SKScene` subclass overriding `didMove`/`update`/`keyDown` while reading MainActor state directly (proves SKScene's inherited MainActor isolation); `@preconcurrency SKPhysicsContactDelegate` conformance; `@MainActor` `NSApplicationDelegate` with the `AVCaptureDevice.requestAccess` MainActor hop; MainActor top-level `main.swift`; `@MainActor static let shared` singletons.
2. `swift test`: **4/4 pass** (Swift Testing works headless on this toolchain) — level integrity, One Euro convergence, selector stick-then-switch hysteresis, ProgressStore round-trip/monotonicity.
3. `swift build -c release`: **clean**.
4. Bundle assembly per §6.3 with §6.2's plist: `codesign --force --sign -` OK · `plutil -lint` OK · PlistBuddy reads `NSCameraUsageDescription` OK · `codesign --verify --deep --strict` OK.
5. `dist/HeadBreakout.app/Contents/MacOS/HeadBreakout --self-test` → `SELFTEST PASS`, exit 0, no GUI, no TCC prompt.

Conclusion: every load-bearing claim in §3, §5, §6, §7 is demonstrated on the target machine, not assumed.

## Appendix B — SAM 2 sources consulted (for D1)

- https://ai.meta.com/research/sam2/ — model overview, promptable video segmentation, streaming memory.
- https://github.com/facebookresearch/sam2 — checkpoints/params, A100 FPS table, Python/PyTorch requirements, Apache 2.0.
- https://huggingface.co/apple/coreml-sam2.1-tiny (and `apple/coreml-sam2-{tiny,small,large}`) — official Core ML conversions, fp16, image-mode, SAM2 Studio.
- https://github.com/avbiswas/sam2-mlx — Apple-silicon (M2 Max) video-tracking latency table used in D1.
- https://github.com/mikeesto/sam2-coreml-python — independent Core ML usage report (seconds-scale single-image inference on M-series).
