# HeadBreakout

**Breakout you play with your body.** Your Mac's webcam tracks your head, and the paddle follows you as you move around the room. Jump at the right moment for a fireball. Bring a friend into frame for instant co-op. Get some exercise while you clear bricks.

![Level 6 — Gauntlet](docs/screenshots/gauntlet.png)

Built entirely on Apple's native stack — Swift 6, SpriteKit, AVFoundation, and the Vision framework. Zero third-party dependencies, zero network access: every camera frame is processed on-device and never leaves your machine.

## Features

- **Head-tracked paddle** — Vision face detection at 30 Hz, One Euro filtering plus frame-rate-independent smoothing for responsive, jitter-free control. Mirrored so moving left moves the paddle left.
- **Room calibration** — press `K` and walk to the left and right edges of your play space; those bounds become the paddle range, so covering the arena means physically crossing your room.
- **Jump → Fireball** — jump as the ball drops toward your paddle and it ignites for 6 seconds, one-shotting every brick it touches. Mistimed jumps get acknowledged, but no reward: the timing is the game.
- **Person ghost** — a translucent silhouette of everyone in frame (Vision person segmentation) renders behind the playfield, with a glowing halo marking whoever has control.
- **Two-player co-op** — a second person in frame gets their own paddle and ball. Shared lives with co-op mercy: a drained ball re-serves free while the partner's ball is in flight. Each player's jump powers their own ball.
- **Six levels** with escalating speed, multi-hit bricks, indestructible bricks, explosive bricks that chain-react, and power-up bricks dropping catchable capsules (wide paddle, slow ball, extra life, bonus points).
- **Persistent progress** — unlocked levels and high score survive restarts.
- **Keyboard fallback** — no camera, no problem: arrow keys always work, and the game fail-softs to keyboard-only if camera access is denied.

| Menu | Co-op | Calibration |
| --- | --- | --- |
| ![Menu](docs/screenshots/menu.png) | ![Co-op](docs/screenshots/coop.png) | ![Calibration](docs/screenshots/calibration.png) |

## Requirements

- macOS 14 or later (built and tested on macOS 15, Apple silicon)
- Xcode 16+ command-line tools (Swift 6)
- A webcam (built-in is fine)

## Build & run

```sh
./scripts/verify.sh     # optional: build + tests + bundle checks + headless self-test
./scripts/make_app.sh   # release build, assemble and ad-hoc sign dist/HeadBreakout.app
open dist/HeadBreakout.app
```

Grant camera access when macOS asks. The `.app` bundle is required — camera permission needs the `NSCameraUsageDescription` in its Info.plist, so running the bare `swift build` binary will not get you a camera prompt.

Ad-hoc signing can re-trigger the permission prompt after rebuilds; set a stable identity with `SIGN_ID="Developer ID Application: …" ./scripts/make_app.sh` if you have one. Reset the camera grant during development with `tccutil reset Camera fyi.johnson.HeadBreakout`.

## Controls

| Key | Action |
| --- | --- |
| ← / → | Move paddle (overrides head control while held) / select level |
| Space | Serve the ball |
| Return | Confirm / resume |
| P | Pause / resume |
| F | Toggle fullscreen (also ⌃⌘F or the green window button) |
| K | Room calibration (from the menu) |
| R | Recenter head mapping on your current position |
| C | Toggle camera control on/off |
| J | Jump (keyboard stand-in for the physical jump) |
| Esc | Back to menu |
| ⌘Q | Quit |

## How it works

The camera pipeline runs on a dedicated queue: `AVCaptureSession` (VGA, 30 fps) → `VNDetectFaceRectanglesRequest` every frame plus `VNGeneratePersonSegmentationRequest` every other frame → a single `Sendable` observation hops to the main actor per frame. A sticky primary-face selector keeps control with the same player (a bystander must appear 1.35× larger for ~1.5 s to take over), and the largest remaining face drives co-op Player 2.

Head-x maps to paddle-x either through a gain around a calibrated center, or — after room calibration — linearly between your walked-out bounds. Jumps are detected from head height against a slow-moving baseline that freezes mid-jump.

The project deliberately evaluated Meta's SAM 2 for tracking and chose Apple's Vision framework instead — on-device Vision runs in ~1–5 ms/frame versus 70–430 ms for SAM 2 video tracking on Apple silicon, and a face box's center is all a one-axis paddle needs. The full evaluation and every other design decision is recorded in [docs/PLAN.md](docs/PLAN.md).

## Development

```sh
swift build    # debug build (Swift 6 strict concurrency, zero warnings)
swift test     # core-logic test suite
```

Game logic that matters (level validation, smoothing filters, face-selector hysteresis, jump detection, dwell capture, calibration store, scoring) lives in the `HeadBreakoutCore` library target, fully covered by `swift test` — the app target is a thin SpriteKit/AppKit shell around it.

There is also a headless test harness: launch with `--debug-remote <command-file>` and append commands (`snapshot <png-path>`, `key <keycode>`, `startnt <level>`, `coop`, `calib`, `state`, `quit`) to drive the app and capture its own window without Screen Recording or Accessibility permissions. All screenshots in this README were taken with it.

## License

[MIT](LICENSE)
