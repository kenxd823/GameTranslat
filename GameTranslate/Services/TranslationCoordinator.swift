import Foundation
import UIKit

struct TranslationHistoryItem: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let sourceEnglish: String
    let translatedThai: String
    let providerName: String
    let ocrMs: Int
    let translateMs: Int
    let fromCache: Bool
}

@MainActor
final class TranslationCoordinator: ObservableObject {
    @Published var settings: TranslatorSettings {
        didSet {
            SettingsStore.shared.save(settings)
            pipManager.updateSettings(settings)
            updateCachedSettingsJSON()
        }
    }

    @Published private(set) var isBroadcastActive: Bool = false
    @Published private(set) var isProcessingFrame: Bool = false
    @Published private(set) var lastEnglishText: String = ""
    @Published private(set) var lastThaiText: String = ""
    @Published private(set) var lastError: String?
    @Published private(set) var framesReceivedCount: Int = 0
    @Published private(set) var lastFrameSizeText: String = "-"
    @Published private(set) var lastLatencyText: String = "-"
    @Published private(set) var lastAnnotatedImage: UIImage?
    private var lastFullScreenSession: FullScreenOverlaySession?
    @Published private(set) var history: [TranslationHistoryItem] = []

    let pipManager = PiPManager()
    private let ocrService = OCRService()
    private let translationService = TranslationService()
    private let overlayRenderer = InPlaceOverlayRenderer()
    private let darwinNotifier = DarwinNotifier()
    private let localIPCServer = LocalIPCServer()
    private let settingsJSONLock = NSLock()
    private var cachedSettingsJSON: Data = Data("{}".utf8)

    private var activeTask: Task<Void, Never>?
    private var lastProcessedSequence: Int = -1
    private var lastTranslatedEnglishKey: String = ""

    var isAppGroupAvailable: Bool {
        AppConstants.sharedContainerURL != nil
    }

    var isBroadcastExtensionEmbedded: Bool {
        guard let plugInsURL = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(
                  at: plugInsURL,
                  includingPropertiesForKeys: nil
              ) else {
            return false
        }
        return items.contains { $0.pathExtension == "appex" }
    }

    var ipcChannelStatusText: String {
        if isAppGroupAvailable {
            return "App Group"
        }
        return "Local IPC"
    }

    init() {
        let loaded = SettingsStore.shared.load()
        self.settings = loaded
        self.pipManager.updateSettings(loaded)
        self.updateCachedSettingsJSON()
        self.setupLocalIPCServer()
        self.setupDarwinObservers()
        self.refreshBroadcastStatusFromDisk()
    }

    deinit {
        activeTask?.cancel()
        darwinNotifier.removeAllObservers()
        localIPCServer.stop()
    }

    // MARK: - Public Controls

    func startPiP() {
        pipManager.startPiP()
    }

    func stopPiP() {
        pipManager.stopPiP()
    }

    func clearHistoryAndCache() {
        history.removeAll()
        lastEnglishText = ""
        lastThaiText = ""
        lastTranslatedEnglishKey = ""
        lastError = nil
        Task {
            await translationService.clearCache()
        }
        pipManager.displaySubtitle(
            thai: "ล้างประวัติและแคชเรียบร้อย\nพร้อมแปลภาษาเกม (EN → TH)",
            badge: "GameTranslate"
        )
    }

    /// Manual translation test (used by TestSandboxView without requiring active Broadcast).
    func translateSampleText(_ english: String) async {
        let clean = TextSimilarity.normalize(english)
        guard !clean.isEmpty else { return }

        isProcessingFrame = true
        lastError = nil
        defer { isProcessingFrame = false }

        do {
            let output = try await translationService.translateEnglishToThai(
                text: clean,
                settings: settings
            )
            applyTranslationResult(
                english: clean,
                output: output,
                ocrMs: 0
            )
        } catch {
            handleError(error)
        }
    }

    /// Manual image OCR + full-screen in-place translation test (used by TestSandboxView with PhotosPicker).
    func translateSampleImage(_ image: UIImage) async {
        let upImage = image.normalizedUpImage()
        guard let cgImage = upImage.cgImage else { return }

        isProcessingFrame = true
        lastError = nil
        defer { isProcessingFrame = false }

        do {
            let ocr = try await ocrService.recognizeEnglishText(
                fromCGImage: cgImage,
                mode: settings.ocrMode,
                filterHUDNoise: settings.filterShortHUDNoise
            )
            let clean = TextSimilarity.normalize(ocr.text)
            guard !ocr.blocks.isEmpty, !clean.isEmpty else {
                lastError = "ไม่พบข้อความภาษาอังกฤษในภาพนี้"
                pipManager.displaySubtitle(
                    thai: "ไม่พบข้อความภาษาอังกฤษในภาพที่เลือก",
                    badge: "OCR Test",
                    isError: true
                )
                return
            }

            let batch = try await translationService.translateBlocks(
                ocr.blocks,
                settings: settings
            )

            let annotated = overlayRenderer.renderAnnotatedImage(
                baseImage: upImage,
                blocks: batch.blocks,
                maxLongestSide: 1440
            )
            lastAnnotatedImage = annotated

            let combinedThai = batch.blocks.map(\.translatedThai).joined(separator: "\n")
            let output = TranslationOutput(
                translatedText: combinedThai,
                fromCache: batch.allFromCache,
                elapsedMs: batch.elapsedMs
            )

            applyTranslationResult(
                english: clean,
                output: output,
                ocrMs: ocr.elapsedMs,
                annotatedImage: annotated
            )

            let session = FullScreenOverlaySession(
                originalImage: upImage,
                annotatedImage: annotated,
                blocks: batch.blocks,
                ocrMs: ocr.elapsedMs,
                translateMs: batch.elapsedMs,
                providerName: settings.provider.shortName
            )
            lastFullScreenSession = session
            FullScreenTranslationStore.shared.present(session)
        } catch {
            handleError(error)
        }
    }

    func reopenLastFullScreenTranslation() {
        if let session = lastFullScreenSession {
            FullScreenTranslationStore.shared.present(session)
        }
    }

    // MARK: - Local IPC Server Setup (Free Apple ID fallback)

    private func updateCachedSettingsJSON() {
        guard let encoded = try? JSONEncoder().encode(settings) else { return }
        settingsJSONLock.lock()
        cachedSettingsJSON = encoded
        settingsJSONLock.unlock()
    }

    private func setupLocalIPCServer() {
        localIPCServer.onSettingsRequest = { [weak self] in
            guard let self = self else { return Data("{}".utf8) }
            self.settingsJSONLock.lock()
            let data = self.cachedSettingsJSON
            self.settingsJSONLock.unlock()
            return data
        }

        localIPCServer.onStatusChange = { [weak self] active in
            Task { @MainActor in
                guard let self = self else { return }
                if active {
                    self.handleBroadcastStarted()
                } else {
                    self.handleBroadcastFinished()
                }
            }
        }

        localIPCServer.onFrameReceived = { [weak self] jpegData, seq, width, height in
            Task { @MainActor in
                self?.processIncomingJPEGData(jpegData, sequence: seq, width: width, height: height)
            }
        }

        localIPCServer.start()
    }

    // MARK: - Broadcast IPC Pipeline

    private func setupDarwinObservers() {
        darwinNotifier.observe(name: AppConstants.Notifications.broadcastStarted) { [weak self] in
            Task { @MainActor in
                self?.handleBroadcastStarted()
            }
        }

        darwinNotifier.observe(name: AppConstants.Notifications.broadcastFinished) { [weak self] in
            Task { @MainActor in
                self?.handleBroadcastFinished()
            }
        }

        darwinNotifier.observe(name: AppConstants.Notifications.newFrameAvailable) { [weak self] in
            Task { @MainActor in
                self?.handleIncomingAppGroupFrame()
            }
        }
    }

    private func handleBroadcastStarted() {
        isBroadcastActive = true
        lastProcessedSequence = -1
        lastTranslatedEnglishKey = ""
        lastError = nil
        pipManager.displaySubtitle(
            thai: "เชื่อมต่อหน้าจอเกมแล้ว • กำลังรอข้อความภาษาอังกฤษ...",
            badge: "LIVE • \(settings.provider.shortName)"
        )
    }

    private func handleBroadcastFinished() {
        isBroadcastActive = false
        activeTask?.cancel()
        pipManager.displaySubtitle(
            thai: "หยุดการแชร์หน้าจอแล้ว",
            badge: "Broadcast หยุดทำงาน"
        )
    }

    private func refreshBroadcastStatusFromDisk() {
        if let meta = FrameEnvelope.read() {
            let isRecent = (Date().timeIntervalSince1970 - meta.timestamp) < 15.0
            isBroadcastActive = meta.broadcastActive && isRecent
        }
    }

    private func handleIncomingAppGroupFrame() {
        guard let frameURL = AppConstants.latestFrameURL else { return }
        let meta = FrameEnvelope.read()
        let seq = meta?.sequence ?? (lastProcessedSequence + 1)
        let width = meta?.imageWidth ?? 0
        let height = meta?.imageHeight ?? 0

        guard let jpegData = try? Data(contentsOf: frameURL), !jpegData.isEmpty else {
            return
        }
        processIncomingJPEGData(jpegData, sequence: seq, width: width, height: height)
    }

    private func processIncomingJPEGData(_ jpegData: Data, sequence: Int, width: Int, height: Int) {
        if sequence > 0 && sequence == lastProcessedSequence {
            return
        }
        lastProcessedSequence = sequence
        isBroadcastActive = true
        if width > 0 && height > 0 {
            lastFrameSizeText = "\(width)×\(height)"
        }
        framesReceivedCount += 1

        // Cancel stale in-flight translation so latest game dialogue always wins
        activeTask?.cancel()
        let currentSettings = self.settings

        activeTask = Task { [weak self] in
            guard let self = self else { return }
            self.isProcessingFrame = true
            defer { self.isProcessingFrame = false }

            do {
                let ocr = try await self.ocrService.recognizeEnglishText(
                    fromJPEGData: jpegData,
                    mode: currentSettings.ocrMode,
                    filterHUDNoise: currentSettings.filterShortHUDNoise
                )
                if Task.isCancelled { return }

                let cleanEnglish = TextSimilarity.normalize(ocr.text)
                guard !cleanEnglish.isEmpty else { return }

                // Skip near-identical text (avoids OCR jitter re-translating the same line)
                let similarity = TextSimilarity.similarityRatio(self.lastTranslatedEnglishKey, cleanEnglish)
                if !self.lastTranslatedEnglishKey.isEmpty && similarity >= currentSettings.textSimilarityThreshold {
                    return
                }

                if currentSettings.pipDisplayMode == .fullScreenAnnotated,
                   !ocr.blocks.isEmpty,
                   let baseImage = UIImage(data: jpegData)?.normalizedUpImage() {
                    let batch = try await self.translationService.translateBlocks(
                        ocr.blocks,
                        settings: currentSettings
                    )
                    if Task.isCancelled { return }

                    let annotated = self.overlayRenderer.renderAnnotatedImage(
                        baseImage: baseImage,
                        blocks: batch.blocks,
                        maxLongestSide: 1080
                    )
                    let combinedThai = batch.blocks.map(\.translatedThai).joined(separator: "\n")
                    let output = TranslationOutput(
                        translatedText: combinedThai,
                        fromCache: batch.allFromCache,
                        elapsedMs: batch.elapsedMs
                    )
                    self.lastTranslatedEnglishKey = cleanEnglish
                    self.lastAnnotatedImage = annotated
                    self.applyTranslationResult(
                        english: cleanEnglish,
                        output: output,
                        ocrMs: ocr.elapsedMs,
                        annotatedImage: annotated
                    )
                } else {
                    let output = try await self.translationService.translateEnglishToThai(
                        text: cleanEnglish,
                        settings: currentSettings
                    )
                    if Task.isCancelled { return }

                    self.lastTranslatedEnglishKey = cleanEnglish
                    self.applyTranslationResult(
                        english: cleanEnglish,
                        output: output,
                        ocrMs: ocr.elapsedMs
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled {
                    self.handleError(error)
                }
            }
        }
    }

    private func applyTranslationResult(
        english: String,
        output: TranslationOutput,
        ocrMs: Int,
        annotatedImage: UIImage? = nil
    ) {
        lastEnglishText = english
        lastThaiText = output.translatedText
        lastError = nil

        let cacheTag = output.fromCache ? " (Cache)" : ""
        lastLatencyText = "OCR \(ocrMs)ms • แปล \(output.elapsedMs)ms\(cacheTag)"

        let badge = "LIVE • \(settings.provider.shortName)\(cacheTag)"
        if settings.pipDisplayMode == .fullScreenAnnotated, let annotated = annotatedImage {
            pipManager.displayAnnotatedImage(annotated, badge: badge)
        } else {
            pipManager.displaySubtitle(
                thai: output.translatedText,
                english: english,
                badge: badge,
                isError: false
            )
        }

        let item = TranslationHistoryItem(
            timestamp: Date(),
            sourceEnglish: english,
            translatedThai: output.translatedText,
            providerName: settings.provider.shortName,
            ocrMs: ocrMs,
            translateMs: output.elapsedMs,
            fromCache: output.fromCache
        )
        history.insert(item, at: 0)
        if history.count > 40 {
            history.removeLast(history.count - 40)
        }
    }

    private func handleError(_ error: Error) {
        let message = error.localizedDescription
        lastError = message
        pipManager.displaySubtitle(
            thai: message,
            english: lastEnglishText.isEmpty ? nil : lastEnglishText,
            badge: "ข้อผิดพลาดการแปล",
            isError: true
        )
    }
}
