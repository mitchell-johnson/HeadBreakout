import AppKit
import AVFoundation
import QuartzCore
import HeadBreakoutCore

/// 192×144 always-on-top overlay: mirrored live preview, per-face boxes
/// (controlling face highlighted), a status dot, and a "KEYS" badge.
///
/// Status dot: green = tracking one face · yellow = several faces (largest is
/// driving) · orange = keyboard override / camera off · red = no face.
final class CameraPreviewView: NSView {
    private let previewLayer: AVCaptureVideoPreviewLayer
    private let primaryBoxLayer = CAShapeLayer()
    private let otherBoxesLayer = CAShapeLayer()
    private let statusDot = CALayer()
    private let keysBadge = CATextLayer()
    private let facesBadge = CATextLayer()
    private var observerID: UUID?
    private var statusObserverID: UUID?

    init(frame: NSRect, previewLayer: AVCaptureVideoPreviewLayer) {
        self.previewLayer = previewLayer
        super.init(frame: frame)
        wantsLayer = true
        alphaValue = Config.previewAlpha   // gameplay under the panel stays visible
        guard let root = layer else { return }
        root.backgroundColor = NSColor.black.cgColor
        root.borderColor = NSColor(white: 1, alpha: 0.35).cgColor
        root.borderWidth = 1
        root.cornerRadius = 6
        root.masksToBounds = true

        previewLayer.frame = bounds
        root.addSublayer(previewLayer)

        for boxLayer in [otherBoxesLayer, primaryBoxLayer] {
            boxLayer.frame = bounds
            boxLayer.fillColor = nil
            root.addSublayer(boxLayer)
        }
        primaryBoxLayer.strokeColor = NSColor.systemGreen.cgColor
        primaryBoxLayer.lineWidth = 2
        otherBoxesLayer.strokeColor = NSColor(white: 1, alpha: 0.4).cgColor
        otherBoxesLayer.lineWidth = 1

        statusDot.frame = CGRect(x: 6, y: bounds.height - 14, width: 8, height: 8)
        statusDot.cornerRadius = 4
        statusDot.backgroundColor = NSColor.systemRed.cgColor
        root.addSublayer(statusDot)

        configureBadge(keysBadge, text: "KEYS", alignment: .right,
                       frame: CGRect(x: bounds.width - 44, y: bounds.height - 17, width: 38, height: 12))
        configureBadge(facesBadge, text: "", alignment: .left,
                       frame: CGRect(x: 6, y: 4, width: 90, height: 12))

        observerID = HeadPose.shared.addObserver { [weak self] obs in self?.apply(obs) }
        statusObserverID = HeadPose.shared.addStatusObserver { [weak self] in self?.refreshStatus() }
        refreshStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        // deinit is nonisolated; hand the Sendable ids back to the MainActor.
        if let id = observerID, let sid = statusObserverID {
            Task { @MainActor in
                HeadPose.shared.removeObserver(id)
                HeadPose.shared.removeStatusObserver(sid)
            }
        }
    }

    private func configureBadge(_ badge: CATextLayer, text: String,
                                alignment: CATextLayerAlignmentMode, frame: CGRect) {
        badge.string = text
        badge.fontSize = 9
        badge.font = NSFont.boldSystemFont(ofSize: 9)
        badge.foregroundColor = NSColor.white.cgColor
        badge.alignmentMode = alignment
        badge.contentsScale = window?.backingScaleFactor ?? 2
        badge.frame = frame
        badge.isHidden = true
        layer?.addSublayer(badge)
    }

    // Observation rects are normalized, bottom-left origin, MIRRORED — exactly
    // matching the mirrored preview layer. View is 4:3 like the VGA feed and
    // macOS layers in a non-flipped view share the bottom-left origin → linear map.
    private func viewRect(_ b: CGRect) -> CGRect {
        CGRect(x: b.minX * bounds.width, y: b.minY * bounds.height,
               width: b.width * bounds.width, height: b.height * bounds.height)
    }

    private func apply(_ obs: HeadObservation) {
        if let win = window, !win.occlusionState.contains(.visible) { return }  // free CPU when hidden

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if obs.hasPrimary {
            let path = CGMutablePath()
            path.addRect(viewRect(obs.primaryBoxMirrored))
            primaryBoxLayer.path = path
        } else {
            primaryBoxLayer.path = nil
        }
        let others = CGMutablePath()
        for box in obs.allBoxesMirrored where box != obs.primaryBoxMirrored {
            others.addRect(viewRect(box))
        }
        otherBoxesLayer.path = others.isEmpty ? nil : others
        CATransaction.commit()

        refreshStatus()
    }

    private func refreshStatus() {
        let pose = HeadPose.shared
        let faceCount = pose.latest?.faceCount ?? 0
        let keyboardMode = !pose.isCameraActive

        let color: NSColor
        if keyboardMode || pose.keyboardOverrideActive {
            color = .systemOrange
        } else if faceCount == 1 {
            color = .systemGreen
        } else if faceCount > 1 {
            color = .systemYellow
        } else {
            color = .systemRed
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        statusDot.backgroundColor = color.cgColor
        keysBadge.isHidden = !keyboardMode
        facesBadge.isHidden = keyboardMode || faceCount <= 1
        if faceCount > 1 { facesBadge.string = "\(faceCount) faces" }
        CATransaction.commit()
    }
}
