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
    @Published private(set) var history: [TranslationHistoryItem] = []

    let pipManager = PiPManager()
    private let ocrService = OCRService()
    private let translationService = TranslationService()
    private let darwinNotifier = DarwinNotifier()

    private var activeTask: Task<Void, Never>?
    private var lastProcessedSequence: Int = -1
    private var lastTranslatedEnglishKey: String = ""

    var isAppGroupAvailable: Bool {
        AppConstants.sharedContainerURL != nil
    }

    init() {
        let loaded = SettingsStore.shared.load()
        self.settings = loaded
        self.pipManager.updateSettings(loaded)
        self.setupDarwinObservers()
        self.refreshBroadcastStatusFromDisk()
    }

    deinit {
        activeTask?.cancel()
        darwinNotifier.removeAllObservers()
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

    /// Manual image OCR + translation test (used by TestSandboxView with PhotosPicker).
    func translateSampleImage(_ image: UIImage) async {
        guard let cgImage = image.cgImage else { return }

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
            guard !clean.isEmpty else {
                lastError = "ไม่พบข้อความภาษาอังกฤษในภาพนี้"
                pipManager.displaySubtitle(
                    thai: "ไม่พบข้อความภาษาอังกฤษในภาพที่เลือก",
                    badge: "OCR Test",
                    isError: true
                )
                return
            }

            let output = try await translationService.translateEnglishToThai(
                text: clean,
                settings: settings
            )
            applyTranslationResult(
                english: clean,
                output: output,
                ocrMs: ocr.elapsedMs
            )
        } catch {
            handleError(error)
        }
    }

    // MARK: - Broadcast IPC Pipeline

    private func setupDarwinObservers() {
        darwinNotifier.observe(name: AppConstants.Notifications.broadcastStarted) { [weak self] in
            Task { @MainActor in
                guard let self = self else { return }
                self.isBroadcastActive = true
                self.lastProcessedSequence = -1
                self.lastTranslatedEnglishKey = ""
                self.lastError = nil
                self.pipManager.displaySubtitle(
                    thai: "เชื่อมต่อหน้าจอเกมแล้ว • กำลังรอข้อความภาษาอังกฤษ...",
                    badge: "LIVE • \(self.settings.provider.shortName)"
                )
            }
        }

        darwinNotifier.observe(name: AppConstants.Notifications.broadcastFinished) { [weak self] in
            Task { @MainActor in
                guard let self = self else { return }
                self.isBroadcastActive = false
                self.activeTask?.cancel()
                self.pipManager.displaySubtitle(
                    thai: "หยุดการแชร์หน้าจอแล้ว",
                    badge: "Broadcast หยุดทำงาน"
                )
            }
        }

        darwinNotifier.observe(name: AppConstants.Notifications.newFrameAvailable) { [weak self] in
            Task { @MainActor in
                self?.handleIncomingBroadcastFrame()
            }
        }
    }

    private func refreshBroadcastStatusFromDisk() {
        if let meta = FrameEnvelope.read() {
            let isRecent = (Date().timeIntervalSince1970 - meta.timestamp) < 15.0
            isBroadcastActive = meta.broadcastActive && isRecent
        }
    }

    private func handleIncomingBroadcastFrame() {
        guard let frameURL = AppConstants.latestFrameURL else { return }
        let meta = FrameEnvelope.read()

        if let meta = meta {
            if meta.sequence == lastProcessedSequence {
                return
            }
            lastProcessedSequence = meta.sequence
            isBroadcastActive = meta.broadcastActive
            lastFrameSizeText = "\(meta.imageWidth)×\(meta.imageHeight)"
        } else {
            isBroadcastActive = true
        }

        guard let jpegData = try? Data(contentsOf: frameURL), !jpegData.isEmpty else {
            return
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
        ocrMs: Int
    ) {
        lastEnglishText = english
        lastThaiText = output.translatedText
        lastError = nil

        let cacheTag = output.fromCache ? " (Cache)" : ""
        lastLatencyText = "OCR \(ocrMs)ms • แปล \(output.elapsedMs)ms\(cacheTag)"

        let badge = "LIVE • \(settings.provider.shortName)\(cacheTag)"
        pipManager.displaySubtitle(
            thai: output.translatedText,
            english: english,
            badge: badge,
            isError: false
        )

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
