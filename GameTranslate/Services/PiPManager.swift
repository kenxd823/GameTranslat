import Foundation
import AVFoundation
import AVKit
import UIKit
import CoreMedia

/// Generates a tiny in-memory silent WAV clip so the Main App stays awake
/// in the background while Picture-in-Picture is active over a game,
/// without interfering with game audio (.mixWithOthers).
private final class SilentAudioKeepAlive {
    private var player: AVAudioPlayer?

    func start() {
        if player?.isPlaying == true { return }
        guard let data = makeSilentWAVData() else { return }
        do {
            let audioPlayer = try AVAudioPlayer(data: data)
            audioPlayer.numberOfLoops = -1
            audioPlayer.volume = 0.0
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer
        } catch {
            // Non-fatal: PiP itself still runs in foreground/background.
        }
    }

    func stop() {
        player?.stop()
        player = nil
    }

    private func makeSilentWAVData() -> Data? {
        let sampleRate: UInt32 = 8000
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let numSamples: UInt32 = sampleRate // 1 second
        let dataSize: UInt32 = numSamples * UInt32(channels) * UInt32(bitsPerSample / 8)
        let chunkSize: UInt32 = 36 + dataSize
        let byteRate: UInt32 = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = channels * (bitsPerSample / 8)

        var data = Data()
        data.append("RIFF".data(using: .ascii)!)
        data.append(littleEndianBytes(chunkSize))
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        data.append(littleEndianBytes(UInt32(16)))
        data.append(littleEndianBytes(UInt16(1))) // PCM
        data.append(littleEndianBytes(channels))
        data.append(littleEndianBytes(sampleRate))
        data.append(littleEndianBytes(byteRate))
        data.append(littleEndianBytes(blockAlign))
        data.append(littleEndianBytes(bitsPerSample))
        data.append("data".data(using: .ascii)!)
        data.append(littleEndianBytes(dataSize))
        data.append(Data(count: Int(dataSize)))
        return data
    }

    private func littleEndianBytes<T: FixedWidthInteger>(_ value: T) -> Data {
        var le = value.littleEndian
        return Data(bytes: &le, count: MemoryLayout<T>.size)
    }
}

/// Manages AVSampleBufferDisplayLayer + AVPictureInPictureController
/// for floating Thai subtitles over any iOS game.
final class PiPManager: NSObject, ObservableObject {
    @Published private(set) var isPiPActive: Bool = false
    @Published private(set) var isPiPPossible: Bool = false
    @Published private(set) var lastErrorMessage: String?

    let displayLayer: AVSampleBufferDisplayLayer = {
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0).cgColor
        return layer
    }()

    private let renderer = PiPSubtitleRenderer()
    private let overlayRenderer = InPlaceOverlayRenderer()
    private let silentKeepAlive = SilentAudioKeepAlive()
    private var pipController: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private var lastAnnotatedImage: UIImage?
    private var lastAnnotatedBadge: String?
    private var lastPayload = SubtitleRenderPayload(
        thaiText: "พร้อมแปลภาษาเกม (EN → TH)\nกดเริ่ม Broadcast หรือใช้ Back Tap แปลทั้งจอ",
        englishText: nil,
        statusBadge: "GameTranslate • พร้อมใช้งาน"
    )
    private var currentSettings = SettingsStore.shared.load()

    override init() {
        super.init()
        configureAudioSession()
        setupPiPController()
        renderCurrentPayload()
    }

    func updateSettings(_ settings: TranslatorSettings) {
        currentSettings = settings
        renderCurrentPayload()
    }

    func displaySubtitle(
        thai: String,
        english: String? = nil,
        badge: String? = nil,
        isError: Bool = false
    ) {
        lastAnnotatedImage = nil
        lastPayload = SubtitleRenderPayload(
            thaiText: thai,
            englishText: english,
            statusBadge: badge,
            isError: isError
        )
        renderCurrentPayload()
    }

    func displayAnnotatedImage(_ image: UIImage, badge: String? = nil) {
        lastAnnotatedImage = image
        lastAnnotatedBadge = badge
        renderCurrentPayload()
    }

    func startPiP() {
        lastErrorMessage = nil
        configureAudioSession()
        renderCurrentPayload()

        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            lastErrorMessage = "อุปกรณ์นี้ไม่รองรับ Picture-in-Picture"
            return
        }

        if pipController == nil {
            setupPiPController()
        }

        guard let controller = pipController else {
            lastErrorMessage = "ไม่สามารถเริ่มต้น PiP Controller ได้"
            return
        }

        silentKeepAlive.start()

        if controller.isPictureInPictureActive {
            return
        }

        // Small delay lets iOS ingest the freshly enqueued sample buffer before starting PiP.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self, let ctrl = self.pipController else { return }
            if ctrl.isPictureInPicturePossible {
                ctrl.startPictureInPicture()
            } else {
                // Retry once more after layer settles
                self.renderCurrentPayload()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    ctrl.startPictureInPicture()
                }
            }
        }
    }

    func stopPiP() {
        pipController?.stopPictureInPicture()
        silentKeepAlive.stop()
        DispatchQueue.main.async {
            self.isPiPActive = false
        }
    }

    // MARK: - Private Setup

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            DispatchQueue.main.async {
                self.lastErrorMessage = "ตั้งค่า Audio Session ไม่สำเร็จ: \(error.localizedDescription)"
            }
        }
    }

    private func setupPiPController() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }

        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.requiresLinearPlayback = true

        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            DispatchQueue.main.async {
                self?.isPiPPossible = ctrl.isPictureInPicturePossible
            }
        }

        self.pipController = controller
    }

    private func renderCurrentPayload() {
        let sampleBuffer: CMSampleBuffer?
        if currentSettings.pipDisplayMode == .fullScreenAnnotated,
           let annotated = lastAnnotatedImage {
            sampleBuffer = overlayRenderer.makePiPSampleBuffer(
                from: annotated,
                badge: lastAnnotatedBadge
            )
        } else {
            sampleBuffer = renderer.renderSampleBuffer(
                payload: lastPayload,
                settings: currentSettings
            )
        }
        guard let sampleBuffer = sampleBuffer else {
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if #available(iOS 17.0, *) {
                let r = self.displayLayer.sampleBufferRenderer
                if r.status == .failed {
                    r.flush()
                }
                r.flush()
                r.enqueue(sampleBuffer)
            } else {
                if self.displayLayer.status == .failed {
                    self.displayLayer.flush()
                }
                self.displayLayer.flush()
                self.displayLayer.enqueue(sampleBuffer)
            }
        }
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension PiPManager: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        silentKeepAlive.start()
        DispatchQueue.main.async {
            self.isPiPActive = true
            self.lastErrorMessage = nil
        }
        renderCurrentPayload()
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        silentKeepAlive.stop()
        DispatchQueue.main.async {
            self.isPiPActive = false
        }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        silentKeepAlive.stop()
        DispatchQueue.main.async {
            self.isPiPActive = false
            self.lastErrorMessage = "เปิดหน้าต่างลอย PiP ไม่สำเร็จ: \(error.localizedDescription)"
        }
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

extension PiPManager: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        // Subtitle overlay stays continuously active.
    }

    func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        return false
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        renderCurrentPayload()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping @Sendable () -> Void
    ) {
        completionHandler()
    }
}
