import ReplayKit
import CoreImage
import CoreVideo
import CoreMedia
import ImageIO
import QuartzCore

/// Ultra-low-memory ReplayKit Broadcast Upload Extension.
/// Stays well under iOS's 50 MB extension limit by:
/// 1. Dropping audio buffers and throttling video frames to `scanIntervalSeconds`.
/// 2. Performing a zero-allocation 16x16 luma diff before creating any CIImage.
/// 3. Cropping to the configured ROI and downscaling to <= 960px before JPEG encoding.
/// 4. Writing the small JPEG (~50-100 KB) to the shared App Group container and
///    signaling the Main App (kept alive via PiP) to run accurate Vision OCR + translation.
final class SampleHandler: RPBroadcastSampleHandler {
    private let ciContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false
    ])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let notifier = DarwinNotifier()
    private let stateLock = NSLock()

    private var settings = SettingsStore.shared.load()
    private var lastProcessedTime: CFTimeInterval = 0
    private var lastSentTime: CFTimeInterval = 0
    private var lastLumaGrid: [UInt8] = []
    private var sequenceNumber: Int = 0
    private var forceNextFrame: Bool = true

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        stateLock.lock()
        settings = SettingsStore.shared.load()
        lastProcessedTime = 0
        lastSentTime = 0
        lastLumaGrid = []
        sequenceNumber = 0
        forceNextFrame = true
        stateLock.unlock()

        notifier.observe(name: AppConstants.Notifications.settingsUpdated) { [weak self] in
            guard let self = self else { return }
            let reloaded = SettingsStore.shared.load()
            self.stateLock.lock()
            self.settings = reloaded
            self.forceNextFrame = true
            self.stateLock.unlock()
        }

        FrameEnvelope.write(FrameEnvelope(
            sequence: 0,
            timestamp: Date().timeIntervalSince1970,
            imageWidth: 0,
            imageHeight: 0,
            orientationRaw: CGImagePropertyOrientation.up.rawValue,
            broadcastActive: true
        ))
        DarwinNotifier.post(name: AppConstants.Notifications.broadcastStarted)
    }

    override func broadcastPaused() {
        // Keep last translated subtitle visible in PiP.
    }

    override func broadcastResumed() {
        stateLock.lock()
        forceNextFrame = true
        stateLock.unlock()
    }

    override func broadcastFinished() {
        notifier.removeAllObservers()
        stateLock.lock()
        let finalSeq = sequenceNumber
        stateLock.unlock()
        FrameEnvelope.write(FrameEnvelope(
            sequence: finalSeq,
            timestamp: Date().timeIntervalSince1970,
            imageWidth: 0,
            imageHeight: 0,
            orientationRaw: CGImagePropertyOrientation.up.rawValue,
            broadcastActive: false
        ))
        DarwinNotifier.post(name: AppConstants.Notifications.broadcastFinished)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }

        let now = CACurrentMediaTime()
        stateLock.lock()
        let currentSettings = settings
        let shouldForce = forceNextFrame
        let interval = max(0.35, currentSettings.scanIntervalSeconds)
        if !shouldForce && (now - lastProcessedTime) < interval {
            stateLock.unlock()
            return
        }
        lastProcessedTime = now
        let previousGrid = lastLumaGrid
        let previousSentTime = lastSentTime
        stateLock.unlock()

        autoreleasepool {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

            // 1. Fast low-RAM frame change detection
            let currentGrid = sampleLumaGrid(from: pixelBuffer, gridSize: 16)
            let heartbeatDue = (now - previousSentTime) >= 6.0
            let hasChanged = shouldForce || heartbeatDue || isSignificantlyDifferent(
                lhs: previousGrid,
                rhs: currentGrid,
                threshold: currentSettings.frameDiffThreshold
            )
            guard hasChanged else { return }

            // 2. Determine sample orientation (important for landscape games!)
            let orientation = sampleOrientation(from: sampleBuffer)

            // 3. Orient, crop to ROI, downscale, and JPEG-encode
            guard let jpegResult = encodeCroppedROI(
                pixelBuffer: pixelBuffer,
                orientation: orientation,
                roi: currentSettings.activeROI,
                maxDimension: 960
            ) else {
                return
            }

            // 4. Write to shared App Group and notify Main App
            guard let frameURL = AppConstants.latestFrameURL else { return }
            do {
                try jpegResult.data.write(to: frameURL, options: .atomic)
                stateLock.lock()
                sequenceNumber += 1
                let seq = sequenceNumber
                lastLumaGrid = currentGrid
                lastSentTime = now
                forceNextFrame = false
                stateLock.unlock()

                FrameEnvelope.write(FrameEnvelope(
                    sequence: seq,
                    timestamp: Date().timeIntervalSince1970,
                    imageWidth: jpegResult.width,
                    imageHeight: jpegResult.height,
                    orientationRaw: orientation.rawValue,
                    broadcastActive: true
                ))
                DarwinNotifier.post(name: AppConstants.Notifications.newFrameAvailable)
            } catch {
                // Ignore transient write errors to keep broadcast alive.
            }
        }
    }

    // MARK: - Orientation & Image Processing

    private func sampleOrientation(from sampleBuffer: CMSampleBuffer) -> CGImagePropertyOrientation {
        guard let attachment = CMGetAttachment(
            sampleBuffer,
            key: RPVideoSampleOrientationKey as CFString,
            attachmentModeOut: nil
        ) as? NSNumber else {
            return .up
        }
        return CGImagePropertyOrientation(rawValue: attachment.uint32Value) ?? .up
    }

    private func encodeCroppedROI(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        roi: NormalizedRect,
        maxDimension: CGFloat
    ) -> (data: Data, width: Int, height: Int)? {
        var image = CIImage(cvPixelBuffer: pixelBuffer)
        if orientation != .up {
            image = image.oriented(orientation)
        }

        // Normalize origin to (0, 0) after orientation transform
        let extent = image.extent
        guard extent.width > 16, extent.height > 16 else { return nil }
        if extent.origin.x != 0 || extent.origin.y != 0 {
            image = image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
        }

        let fullW = image.extent.width
        let fullH = image.extent.height
        let clamped = roi.clamped

        // Convert top-left normalized ROI to CoreImage bottom-left coordinates
        let cropX = floor(CGFloat(clamped.x) * fullW)
        let cropW = max(16, floor(CGFloat(clamped.width) * fullW))
        let cropH = max(16, floor(CGFloat(clamped.height) * fullH))
        let cropY = floor((1.0 - CGFloat(clamped.y) - CGFloat(clamped.height)) * fullH)
        let cropRect = CGRect(x: cropX, y: max(0, cropY), width: cropW, height: cropH)
            .intersection(image.extent)

        guard cropRect.width >= 16, cropRect.height >= 16 else { return nil }
        var cropped = image.cropped(to: cropRect)
        cropped = cropped.transformed(by: CGAffineTransform(translationX: -cropRect.origin.x, y: -cropRect.origin.y))

        let longestSide = max(cropped.extent.width, cropped.extent.height)
        if longestSide > maxDimension {
            let scale = maxDimension / longestSide
            cropped = cropped.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }

        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.72
        ]
        guard let jpegData = ciContext.jpegRepresentation(of: cropped, colorSpace: colorSpace, options: options) else {
            return nil
        }

        return (
            data: jpegData,
            width: Int(cropped.extent.width.rounded()),
            height: Int(cropped.extent.height.rounded())
        )
    }

    // MARK: - Low-RAM Luma Grid Diff

    private func sampleLumaGrid(from pixelBuffer: CVPixelBuffer, gridSize: Int) -> [UInt8] {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        var samples = [UInt8]()
        samples.reserveCapacity(gridSize * gridSize)

        let planeCount = CVPixelBufferGetPlaneCount(pixelBuffer)
        if planeCount > 0 {
            // Bi-planar YCbCr (420v / 420f): Plane 0 is already 8-bit luma (Y)
            guard let baseAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else {
                return samples
            }
            let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            guard width > 0, height > 0 else { return samples }

            let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)
            for gy in 0..<gridSize {
                let py = (gy * height) / gridSize
                let rowOffset = py * bytesPerRow
                for gx in 0..<gridSize {
                    let px = (gx * width) / gridSize
                    samples.append(ptr[rowOffset + px])
                }
            }
        } else {
            // Interleaved 32BGRA fallback
            guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
                return samples
            }
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            guard width > 0, height > 0 else { return samples }

            let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)
            for gy in 0..<gridSize {
                let py = (gy * height) / gridSize
                let rowOffset = py * bytesPerRow
                for gx in 0..<gridSize {
                    let px = (gx * width) / gridSize
                    let pixelOffset = rowOffset + px * 4
                    let b = Int(ptr[pixelOffset])
                    let g = Int(ptr[pixelOffset + 1])
                    let r = Int(ptr[pixelOffset + 2])
                    let y = (r * 77 + g * 150 + b * 29) >> 8
                    samples.append(UInt8(clamping: y))
                }
            }
        }
        return samples
    }

    private func isSignificantlyDifferent(lhs: [UInt8], rhs: [UInt8], threshold: Double) -> Bool {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return true }
        var totalDiff = 0
        for i in 0..<lhs.count {
            totalDiff += abs(Int(lhs[i]) - Int(rhs[i]))
        }
        let meanDiff = Double(totalDiff) / Double(lhs.count * 255)
        return meanDiff >= max(0.003, threshold)
    }
}
