import AVFoundation
import Vision
import QuartzCore
import CoreGraphics
import CoreImage
import HeadBreakoutCore

/// AVCapture + Vision pipeline (D1/D3/D5).
/// INVARIANT: every mutable property below is read/written ONLY on `videoQueue`;
/// only `Sendable` values (HeadObservation) escape — hence `@unchecked Sendable`.
final class FaceTrackingEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let captureSession = AVCaptureSession()          // config mutations happen on videoQueue only
    private let videoQueue = DispatchQueue(label: "headbreakout.video", qos: .userInteractive)
    private let faceRequest = VNDetectFaceRectanglesRequest()
    private let personRequest: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .fast                 // small mask, ~ms — it's a ghost, not a matte
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()
    private let ciContext = CIContext()
    private var frameCount = 0
    private var xFilter = OneEuroFilter(minCutoff: Config.oneEuroMinCutoff,
                                        beta: Config.oneEuroBeta, dCutoff: 1.0)
    private var x2Filter = OneEuroFilter(minCutoff: Config.oneEuroMinCutoff,
                                         beta: Config.oneEuroBeta, dCutoff: 1.0)
    private var selector = PrimaryFaceSelector()

    func start() { videoQueue.async { [self] in configureAndRun() } }
    func stop() { videoQueue.async { [self] in if captureSession.isRunning { captureSession.stopRunning() } } }

    private func configureAndRun() {
        guard !captureSession.isRunning else { return }
        captureSession.beginConfiguration()
        captureSession.sessionPreset = .vga640x480                       // D3: VGA is plenty
        guard let device = AVCaptureDevice.default(for: .video),         // built-in cam; external OK too
              let input = try? AVCaptureDeviceInput(device: device),
              captureSession.canAddInput(input)
        else {
            captureSession.commitConfiguration()
            failSoftToKeyboard()
            return
        }
        captureSession.addInput(input)
        // Best-effort 30fps lock. Only assign when the active format supports
        // it: external DAL cameras (e.g. Logitech C922) throw NSInvalidArgument
        // from setActiveVideoMinFrameDuration for unsupported durations, and an
        // ObjC exception on this queue aborts the process.
        let want = CMTime(value: 1, timescale: 30)
        let supportsWanted = device.activeFormat.videoSupportedFrameRateRanges
            .contains { $0.minFrameDuration <= want && want <= $0.maxFrameDuration }
        if supportsWanted, (try? device.lockForConfiguration()) != nil {
            device.activeVideoMinFrameDuration = want
            device.unlockForConfiguration()
        }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings =
            [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true                      // never queue stale frames
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard captureSession.canAddOutput(output) else {
            captureSession.commitConfiguration()
            failSoftToKeyboard()
            return
        }
        captureSession.addOutput(output)
        if let conn = output.connection(with: .video), conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = false                                 // D3: mirror ONCE, in code
        }
        captureSession.commitConfiguration()
        // The preview layer's connection only exists once inputs are attached
        // (the layer is created before start()), so its mirroring is applied
        // here rather than in makePreviewLayer().
        for conn in captureSession.connections where conn.videoPreviewLayer != nil {
            if conn.isVideoMirroringSupported {
                conn.automaticallyAdjustsVideoMirroring = false
                conn.isVideoMirrored = true                              // D3: preview looks like a mirror
            }
        }
        captureSession.startRunning()                                    // blocking → videoQueue only
    }

    private func failSoftToKeyboard() {
        Task { @MainActor in HeadPose.shared.trackingMode = .keyboardOnly }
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
        frameCount &+= 1
        let wantMask = frameCount % Config.segmentationFrameStride == 0
        try? handler.perform(wantMask ? [faceRequest, personRequest] : [faceRequest])
        let faces: [VNFaceObservation] = faceRequest.results ?? []
        let now = CACurrentMediaTime()

        // Person ghost: publish the segmentation mask (unmirrored image space;
        // the ghost sprite mirrors itself). ~15 Hz is plenty for a silhouette.
        if wantMask, let mask = personRequest.results?.first?.pixelBuffer {
            let ci = CIImage(cvPixelBuffer: mask)
            if let cg = ciContext.createCGImage(ci, from: ci.extent) {
                let boxed = SendableImage(cg: cg, timestamp: now)
                Task { @MainActor in HeadPose.shared.ingestMask(boxed) }
            }
        }

        // Vision boundingBox: normalized [0,1]², BOTTOM-LEFT origin, unmirrored image space.
        // Horizontal mirror: x' = 1 − maxX (y untouched) → head-left = paddle-left.
        let mirrored = faces.map { f -> CGRect in
            let b = f.boundingBox
            return CGRect(x: 1 - b.maxX, y: b.minY, width: b.width, height: b.height)
        }
        let primaryIdx = selector.selectPrimary(boxes: mirrored, now: now)

        let obs: HeadObservation
        if let i = primaryIdx {
            let sx = xFilter.filter(Double(mirrored[i].midX), at: now)
            // Co-op player 2: the largest remaining face, with its own smoothing.
            var sx2: Double?
            var box2 = CGRect.zero
            if let j = mirrored.indices.filter({ $0 != i })
                .max(by: { mirrored[$0].width * mirrored[$0].height
                         < mirrored[$1].width * mirrored[$1].height }) {
                sx2 = x2Filter.filter(Double(mirrored[j].midX), at: now)
                box2 = mirrored[j]
            } else {
                x2Filter.reset()
            }
            obs = HeadObservation(mirroredX: sx, faceCount: mirrored.count,
                                  primaryBoxMirrored: mirrored[i],
                                  allBoxesMirrored: mirrored,
                                  secondaryX: sx2, secondaryBoxMirrored: box2,
                                  timestamp: now)
        } else {
            xFilter.reset()                                              // no lerp-from-stale on reacquire
            x2Filter.reset()
            // No primary this frame (empty frame, or D2 loss grace with other
            // faces present): primaryBoxMirrored == .zero is the sentinel
            // (obs.hasPrimary == false); mirroredX is a placeholder that
            // consumers must not treat as a head position.
            obs = HeadObservation(mirroredX: 0.5, faceCount: mirrored.count,
                                  primaryBoxMirrored: .zero,
                                  allBoxesMirrored: mirrored, timestamp: now)
        }
        Task { @MainActor in HeadPose.shared.ingest(obs) }               // D5 boundary
    }
}
