import Foundation
import ScreenCaptureKit
import CoreMedia
import CoreImage
import CoreVideo
import AppKit
import WindowSnapCapture

@MainActor
protocol RegionCaptureDelegate: AnyObject, Sendable {
    func captureEngine(_ engine: RegionCaptureEngine, didOutputFrame image: CGImage)
    func captureEngine(_ engine: RegionCaptureEngine, didFailWithError error: Error)
}

// The session actor owns lifecycle state. outputLock protects the weak outputs and
// cropRectLock protects the crop. Only sampleHandlerQueue renders frames, accesses
// pixel buffer pools and calls the frame sink. Preview callbacks run on MainActor.
final class RegionCaptureEngine: NSObject, @unchecked Sendable {
    private let session = CaptureSessionStateMachine()
    private let outputLock = NSLock()
    private weak var preview: RegionCaptureDelegate?
    private weak var sink: RegionFrameSink?

    var delegate: RegionCaptureDelegate? {
        get { outputLock.withLock { preview } }
        set { outputLock.withLock { preview = newValue } }
    }

    var frameSink: RegionFrameSink? {
        get { outputLock.withLock { sink } }
        set { outputLock.withLock { sink = newValue } }
    }

    private let displayID: CGDirectDisplayID
    private var _cropRect: CGRect
    private let frameRate: Int
    private let sampleHandlerQueue = DispatchQueue(
        label: "com.windowsnap.regionshare.sample-handler",
        qos: .userInteractive
    )

    private let cropRectLock = NSLock()
    private var cropRect: CGRect {
        get {
            cropRectLock.lock()
            defer { cropRectLock.unlock() }
            return _cropRect
        }
        set {
            cropRectLock.lock()
            _cropRect = newValue
            cropRectLock.unlock()
        }
    }

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let outputColorSpace = CGColorSpaceCreateDeviceRGB()

    // Serial sample queue guarantees single-threaded access, so one reusable pool per size is safe.
    private var pixelBufferPools: [String: CVPixelBufferPool] = [:]

    init(displayID: CGDirectDisplayID, cropRect: CGRect, frameRate: Int = 30) {
        self.displayID = displayID
        self._cropRect = cropRect
        self.frameRate = frameRate
        super.init()
    }

    func updateCropRect(_ rect: CGRect) {
        cropRect = rect
    }

    /// Detaches both outputs synchronously, including before a queued start runs.
    func requestStop() {
        outputLock.withLock {
            preview = nil
            sink = nil
        }
    }

    func startCapture() async throws {
        try await session.start { @Sendable token in
            try await self.launchStream(token: token)
        }
    }

    func stopCapture() async {
        requestStop()
        await session.stop()
    }

    private func launchStream(token: UInt64) async throws -> CaptureSessionStateMachine.StopOperation {
        guard delegate != nil || frameSink != nil else { throw CancellationError() }
        let content = try await SCShareableContent.current
        try Task.checkCancellation()
        guard delegate != nil || frameSink != nil else { throw CancellationError() }

        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }

        let excludedWindows: [SCWindow]
        if let bundleID = Bundle.main.bundleIdentifier {
            excludedWindows = content.windows.filter { $0.owningApplication?.bundleIdentifier == bundleID }
        } else {
            excludedWindows = []
        }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)

        let config = SCStreamConfiguration()
        config.width = Int(display.width)
        config.height = Int(display.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(frameRate))
        config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 3

        let owner = try CaptureStreamOwner(
            filter: filter,
            configuration: config,
            sampleHandlerQueue: sampleHandlerQueue,
            handler: { [weak self] sample in self?.processSampleBuffer(sample) },
            onFailure: { [weak self] error in
                Task { [weak self] in
                    guard let self, await self.session.didFail(token: token, error: error) else { return }
                    AppLog.regionShare.error("Stream stopped with error: \(error.localizedDescription, privacy: .public)")
                    await MainActor.run {
                        self.delegate?.captureEngine(self, didFailWithError: error)
                    }
                }
            }
        )
        try await owner.start()
        AppLog.regionShare.info("Capture started for display \(self.displayID)")
        return { await owner.stop() }
    }

    private func processSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        // Capture sink references once; only render what an active sink consumes.
        let (activeDelegate, activeFrameSink) = outputLock.withLock { (preview, sink) }
        if activeDelegate == nil && activeFrameSink == nil { return }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)

        let displayBounds = CGDisplayBounds(displayID)
        guard displayBounds.width > 0, displayBounds.height > 0 else { return }
        let scaleX = CGFloat(CVPixelBufferGetWidth(pixelBuffer)) / displayBounds.width
        let scaleY = CGFloat(CVPixelBufferGetHeight(pixelBuffer)) / displayBounds.height

        let currentCropRect = cropRect
        let localX = currentCropRect.origin.x - displayBounds.origin.x
        let localYFromBottom = currentCropRect.origin.y - displayBounds.origin.y
        let localYFromTop = displayBounds.height - localYFromBottom - currentCropRect.height

        let scaledCropRect = CGRect(
            x: localX * scaleX,
            y: localYFromTop * scaleY,
            width: currentCropRect.width * scaleX,
            height: currentCropRect.height * scaleY
        )

        let pixelWidth = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let pixelHeight = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let clampedCropRect = scaledCropRect.intersection(
            CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        )

        guard clampedCropRect.width > 0, clampedCropRect.height > 0 else { return }

        let outputWidth = max(1, Int(clampedCropRect.width.rounded(.down)))
        let outputHeight = max(1, Int(clampedCropRect.height.rounded(.down)))
        let outputRect = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)

        var renderedImage: CGImage?
        var renderedPixelBuffer: CVPixelBuffer?
        autoreleasepool {
            let croppedImage = ciImage.cropped(to: clampedCropRect)
            let translatedImage = croppedImage.transformed(
                by: CGAffineTransform(
                    translationX: -clampedCropRect.origin.x,
                    y: -clampedCropRect.origin.y
                )
            )

            // Mirror preview needs a CGImage; the frame sink (virtual camera) needs a pixel
            // buffer. Only render the output that a sink is actually attached to.
            if activeDelegate != nil {
                renderedImage = ciContext.createCGImage(
                    translatedImage,
                    from: outputRect,
                    format: .BGRA8,
                    colorSpace: outputColorSpace
                )
            }

            if activeFrameSink != nil,
               let buffer = makePooledPixelBuffer(width: outputWidth, height: outputHeight) {
                ciContext.render(
                    translatedImage,
                    to: buffer,
                    bounds: outputRect,
                    colorSpace: outputColorSpace
                )
                renderedPixelBuffer = buffer
            }
        }

        if let renderedPixelBuffer, activeFrameSink === frameSink {
            activeFrameSink?.regionCaptureDidOutputFrame(
                renderedPixelBuffer,
                presentationTime: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            )
        }

        if let cgImage = renderedImage {
            DispatchQueue.main.async { [weak self, weak activeDelegate] in
                guard let self, let activeDelegate, activeDelegate === self.delegate else { return }
                activeDelegate.captureEngine(self, didOutputFrame: cgImage)
            }
        }
    }

    private func makePooledPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        let key = "\(width)x\(height)"
        let pool: CVPixelBufferPool
        if let existing = pixelBufferPools[key] {
            pool = existing
        } else {
            let poolAttributes = [kCVPixelBufferPoolMinimumBufferCountKey: 3] as CFDictionary
            let pixelAttributes = [
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
            ] as CFDictionary
            var createdPool: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(
                kCFAllocatorDefault,
                poolAttributes,
                pixelAttributes,
                &createdPool
            ) == kCVReturnSuccess, let createdPool else {
                return nil
            }
            pixelBufferPools[key] = createdPool
            pool = createdPool
        }

        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(
            kCFAllocatorDefault,
            pool,
            &pixelBuffer
        ) == kCVReturnSuccess else {
            return nil
        }
        return pixelBuffer
    }

    enum CaptureError: LocalizedError {
        case displayNotFound
        case permissionDenied
        case streamCreationFailed

        var errorDescription: String? {
            switch self {
            case .displayNotFound:
                return "Display not found"
            case .permissionDenied:
                return "Screen recording permission denied"
            case .streamCreationFailed:
                return "Failed to create capture stream"
            }
        }
    }
}

/// Keeps one generation's stream and delegate alive through shutdown.
private actor CaptureStreamOwner {
    private let stream: SCStream
    private let output: CaptureStreamOutput

    init(
        filter: SCContentFilter,
        configuration: SCStreamConfiguration,
        sampleHandlerQueue: DispatchQueue,
        handler: @escaping @Sendable (CMSampleBuffer) -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) throws {
        let output = CaptureStreamOutput(handler: handler, onFailure: onFailure)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: sampleHandlerQueue)
        self.output = output
        self.stream = stream
    }

    func start() async throws {
        try await stream.startCapture()
    }

    func stop() async {
        defer { withExtendedLifetime(output) {} }
        do {
            try await stream.stopCapture()
        } catch {
            AppLog.regionShare.error("Error stopping capture: \(error.localizedDescription, privacy: .public)")
        }
    }
}

private final class CaptureStreamOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    private let handler: @Sendable (CMSampleBuffer) -> Void
    private let onFailure: @Sendable (Error) -> Void

    init(
        handler: @escaping @Sendable (CMSampleBuffer) -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) {
        self.handler = handler
        self.onFailure = onFailure
        super.init()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onFailure(error)
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen else { return }
        handler(sampleBuffer)
    }
}
