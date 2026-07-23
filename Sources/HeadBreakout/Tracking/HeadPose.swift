import Foundation
import CoreGraphics
import HeadBreakoutCore

enum TrackingMode: Sendable { case camera, keyboardOnly }

/// CGImage is immutable; this box just carries one across the
/// videoQueue → MainActor hop under strict concurrency. The capture timestamp
/// rides along so out-of-order Task delivery can be rejected, as for
/// observations.
struct SendableImage: @unchecked Sendable {
    let cg: CGImage
    let timestamp: TimeInterval
}

/// The MainActor rendezvous for tracking data (D5): the camera engine's only
/// interaction with the UI world is `HeadPose.shared.ingest(_:)`.
@MainActor
final class HeadPose {
    static let shared = HeadPose()

    private(set) var latest: HeadObservation?
    /// Latest person-segmentation mask (unmirrored image space) and a cheap
    /// change counter so consumers rebuild textures only on new masks.
    private(set) var personMask: CGImage?
    private(set) var personMaskStamp = 0
    private var lastMaskTimestamp: TimeInterval = -1
    /// Timestamp of the last observation that actually contained a face
    /// (faceless observations keep arriving at 30 Hz with fresh timestamps,
    /// so `latest.timestamp` alone cannot drive the face-lost check).
    private(set) var lastFaceSeenAt: TimeInterval = 0

    var trackingMode: TrackingMode = .keyboardOnly { didSet { notifyStatus() } }
    /// `C` key toggle: camera control on/off without stopping the session.
    var cameraControlEnabled = true { didSet { notifyStatus() } }
    /// Set by GameScene while arrow keys override head control (drives the preview dot).
    var keyboardOverrideActive = false {
        didSet { if oldValue != keyboardOverrideActive { notifyStatus() } }
    }

    var isCameraActive: Bool { trackingMode == .camera && cameraControlEnabled }

    private var observers: [UUID: (HeadObservation) -> Void] = [:]
    private var statusObservers: [UUID: () -> Void] = [:]

    func ingestMask(_ image: SendableImage) {
        guard image.timestamp > lastMaskTimestamp else { return }  // unordered Task delivery guard
        lastMaskTimestamp = image.timestamp
        personMask = image.cg
        personMaskStamp &+= 1
    }

    func ingest(_ obs: HeadObservation) {
        if let cur = latest, obs.timestamp <= cur.timestamp { return }   // unordered Task delivery guard
        latest = obs
        if obs.faceCount > 0 { lastFaceSeenAt = obs.timestamp }
        for cb in observers.values { cb(obs) }                           // preview overlay subscribes
    }

    /// True when camera control is on but no face has been seen for `grace`
    /// (also true before the first face — drives auto-pause).
    func isFaceLost(now: TimeInterval, grace: TimeInterval) -> Bool {
        isCameraActive && (now - lastFaceSeenAt) > grace
    }

    func addObserver(_ cb: @escaping (HeadObservation) -> Void) -> UUID {
        let id = UUID()
        observers[id] = cb
        return id
    }
    func removeObserver(_ id: UUID) { observers[id] = nil }

    func addStatusObserver(_ cb: @escaping () -> Void) -> UUID {
        let id = UUID()
        statusObservers[id] = cb
        return id
    }
    func removeStatusObserver(_ id: UUID) { statusObservers[id] = nil }

    private func notifyStatus() {
        for cb in statusObservers.values { cb() }
    }
}
