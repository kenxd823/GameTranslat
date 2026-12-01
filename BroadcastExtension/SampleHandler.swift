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
/// 4. Delivering the small JPEG (~50-100 KB) to the Main App via App Group (when available)
///    or automatically falling back to Localhost HTTP (`127.0.0.1:49281`) for Free Apple IDs.
final class SampleHandler: RPBroadcastSampleHandler {
    private let ciContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false
    ])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let notifier = DarwinNotifier()
    private let stateLock = NSLock()
    private let localIPCBaseURL = "http://127.0.0.1:49281"

    private lazy var localSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.0
        config.timeoutIntervalForResource = 3.0
        config.waitsForConnectivity = false
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: config)
    }()

    private var settings = SettingsStore.shared.load()
    private var lastProcessedTime: CFTimeInterval = 0
    private var lastSentTime: CFTimeInterval = 0
    private var lastSettingsPullTime: CFTimeInterval = 0
    private var lastLumaGrid: [UInt8] = []
    private var sequenceNumber: Int = 0
    private var forceNextFrame: Bool = true
    private var isUploadingFrame: Bool = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        stateLock.lock()
        settings = SettingsStore.shared.load()
        lastProcessedTime = 0
        lastSentTime = 0
        lastSettingsPullTime = 0
        lastLumaGrid = []
        sequenceNumber = 0
        forceNextFrame = true
        isUploadingFrame = false
        stateLock.unlock()

        notifier.observe(name: AppConstants.Notifications.settingsUpdated) { [weak self] in
            guard let self = self else { return }
            self.refreshSettingsFromAvailableSource()
        }

        // Pull latest ROI/scan settings from Local IPC in case App Group is unavailable
        pullSettingsFromLocalIPC()

        FrameEnvelope.write(FrameEnvelope(
            sequence: 0,
            timestamp: Date().timeIntervalSince1970,
            imageWidth: 0,
            imageHeight: 0,
            orientationRaw: CGImagePropertyOrientation.up.rawValue,
            broadcastActive: true
        ))
        DarwinNotifier.post(name: AppConstants.Notifications.broadcastStarted)
        postStatusToLocalIPC(active: true)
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
        postStatusToLocalIPC(active: false)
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
        let shouldPullSettings = (AppConstants.sharedContainerURL == nil) && ((now - lastSettingsPullTime) >= 5.0)
        if shouldPullSettings {
            lastSettingsPullTime = now
        }
        stateLock.unlock()

        if shouldPullSettings {
            pullSettingsFromLocalIPC()
        }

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

            stateLock.lock()
            sequenceNumber += 1
            let seq = sequenceNumber
            lastLumaGrid = currentGrid
            lastSentTime = now
            forceNextFrame = false
            stateLock.unlock()

            // 4. Primary channel: App Group + Darwin Notification (when available)
            var wroteToAppGroup = false
            if let frameURL = AppConstants.latestFrameURL {
                do {
                    try jpegResult.data.write(to: frameURL, options: .atomic)
                    FrameEnvelope.write(FrameEnvelope(
                        sequence: seq,
                        timestamp: Date().timeIntervalSince1970,
                        imageWidth: jpegResult.width,
                        imageHeight: jpegResult.height,
                        orientationRaw: orientation.rawValue,
                        broadcastActive: true
                    ))
                    DarwinNotifier.post(name: AppConstants.Notifications.newFrameAvailable)
                    wroteToAppGroup = true
                } catch {
                    wroteToAppGroup = false
                }
            }

            // 5. Fallback channel: Localhost HTTP IPC (works even on Free Apple IDs without App Groups!)
            if !wroteToAppGroup {
                postFrameToLocalIPC(
                    jpegData: jpegResult.data,
                    sequence: seq,
                    width: jpegResult.width,
                    height: jpegResult.height
                )
            }
        }
    }

    // MARK: - Local IPC (127.0.0.1:49281) Fallback

    private func refreshSettingsFromAvailableSource() {
        if AppConstants.sharedContainerURL != nil {
            let reloaded = SettingsStore.shared.load()
            stateLock.lock()
            settings = reloaded
            forceNextFrame = true
            stateLock.unlock()
        } else {
            pullSettingsFromLocalIPC()
        }
    }

    private func pullSettingsFromLocalIPC() {
        guard let url = URL(string: "\(localIPCBaseURL)/settings") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        localSession.dataTask(with: request) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let decoded = try? JSONDecoder().decode(TranslatorSettings.self, from: data) else {
                return
            }
            self.stateLock.lock()
            self.settings = decoded
            self.forceNextFrame = true
            self.stateLock.unlock()
        }.resume()
    }

    private func postStatusToLocalIPC(active: Bool) {
        guard let url = URL(string: "\(localIPCBaseURL)/status") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data((active ? "started" : "finished").utf8)
        localSession.dataTask(with: request) { _, _, _ in }.resume()
    }

    private func postFrameToLocalIPC(jpegData: Data, sequence: Int, width: Int, height: Int) {
        stateLock.lock()
        if isUploadingFrame {
            stateLock.unlock()
            return
        }
        isUploadingFrame = true
        stateLock.unlock()

        guard let url = URL(string: "\(localIPCBaseURL)/frame") else {
            stateLock.lock()
            isUploadingFrame = false
            stateLock.unlock()
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue("\(sequence)", forHTTPHeaderField: "X-Seq")
        request.setValue("\(width)", forHTTPHeaderField: "X-Width")
        request.setValue("\(height)", forHTTPHeaderField: "X-Height")
        request.httpBody = jpegData

        localSession.dataTask(with: request) { [weak self] _, _, _ in
            guard let self = self else { return }
            self.stateLock.lock()
            self.isUploadingFrame = false
            self.stateLock.unlock()
        }.resume()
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

        let extent = image.extent
        guard extent.width > 16, extent.height > 16 else { return nil }
        if extent.origin.x != 0 || extent.origin.y != 0 {
            image = image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
        }

        let fullW = image.extent.width
        let fullH = image.extent.height
        let clamped = roi.clamped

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
