import Foundation
import CoreGraphics

/// The single value that crosses the videoQueue → MainActor boundary.
///
/// All rects are normalized [0,1]², bottom-left origin, and already mirrored
/// (x' = 1 − maxX) so they match both the mirrored preview layer and the
/// head-left = paddle-left control convention. Any future tracking source
/// (SAM 2 sidecar, body pose, …) only has to produce these.
public struct HeadObservation: Sendable {
    /// One-Euro-smoothed mirrored x of the primary face center, in [0,1].
    public let mirroredX: Double
    public let faceCount: Int
    public let primaryBoxMirrored: CGRect
    public let allBoxesMirrored: [CGRect]
    /// Co-op: smoothed mirrored x of the largest non-primary face, when present.
    public let secondaryX: Double?
    /// Sentinel `.zero` when no second player is tracked this frame.
    public let secondaryBoxMirrored: CGRect
    /// CACurrentMediaTime()-based capture timestamp.
    public let timestamp: TimeInterval

    public var hasSecondary: Bool { secondaryBoxMirrored != .zero }

    /// True only when a primary face was selected this frame. When false,
    /// `mirroredX` is a 0.5 placeholder and MUST NOT drive control — during
    /// the D2 loss-grace window (primary vanished but other faces remain)
    /// the selector returns nil and the engine emits `primaryBoxMirrored ==
    /// .zero` as the sentinel (a real detection can never be a zero rect).
    public var hasPrimary: Bool { primaryBoxMirrored != .zero }

    public init(mirroredX: Double, faceCount: Int, primaryBoxMirrored: CGRect,
                allBoxesMirrored: [CGRect], secondaryX: Double? = nil,
                secondaryBoxMirrored: CGRect = .zero, timestamp: TimeInterval) {
        self.mirroredX = mirroredX
        self.faceCount = faceCount
        self.primaryBoxMirrored = primaryBoxMirrored
        self.allBoxesMirrored = allBoxesMirrored
        self.secondaryX = secondaryX
        self.secondaryBoxMirrored = secondaryBoxMirrored
        self.timestamp = timestamp
    }
}
