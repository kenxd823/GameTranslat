import Foundation
import AppIntents
import UniformTypeIdentifiers
import UIKit

enum ScreenIntentError: LocalizedError {
    case invalidImage
    case noTextDetected

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "ไม่สามารถอ่านไฟล์ภาพหน้าจอได้"
        case .noTextDetected:
            return "ไม่พบข้อความภาษาอังกฤษบนหน้าจอนี้"
        }
    }
}

/// Shared helper that runs full-screen block OCR -> Batch EN->TH translation -> In-Place rendering.
enum FullScreenTranslationPipeline {
    static func translateImageData(_ data: Data) async throws -> FullScreenOverlaySession {
        guard let rawImage = UIImage(data: data) else {
            throw ScreenIntentError.invalidImage
        }
        let upImage = rawImage.normalizedUpImage()
        guard let cgImage = upImage.cgImage else {
            throw ScreenIntentError.invalidImage
        }

        let settings = SettingsStore.shared.load()
        let ocrService = OCRService()
        let translationService = TranslationService()
        let renderer = InPlaceOverlayRenderer()

        let ocr = try await ocrService.recognizeEnglishText(
            fromCGImage: cgImage,
            mode: settings.ocrMode,
            filterHUDNoise: settings.filterShortHUDNoise
        )
        guard !ocr.blocks.isEmpty else {
            throw ScreenIntentError.noTextDetected
        }

        let batch = try await translationService.translateBlocks(
            ocr.blocks,
            settings: settings
        )

        let annotated = renderer.renderAnnotatedImage(
            baseImage: upImage,
            blocks: batch.blocks,
            maxLongestSide: 1440
        )

        return FullScreenOverlaySession(
            originalImage: upImage,
            annotatedImage: annotated,
            blocks: batch.blocks,
            ocrMs: ocr.elapsedMs,
            translateMs: batch.elapsedMs,
            providerName: settings.provider.shortName
        )
    }
}

/// Action 1 (Recommended with Back Tap + Quick Look):
/// Translates the entire game screenshot in-place and returns the annotated Thai JPEG image
/// WITHOUT leaving the game! Chain with Shortcuts' built-in "Quick Look" action to pop it full-screen over the game.
struct TranslateGameImageToThaiIntent: AppIntent {
    static var title: LocalizedStringResource = "แปลหน้าจอเกมเป็นภาพไทย (EN → TH)"
    static var description = IntentDescription("อ่านข้อความภาษาอังกฤษทั้งหน้าจอเกมและวาดคำแปลภาษาไทยทับลงตำแหน่งเดิม ส่งออกเป็นภาพสำหรับแสดงด้วย Quick Look")
    static var openAppWhenRun: Bool = false

    @Parameter(
        title: "ภาพหน้าจอเกม",
        description: "ภาพจากคำสั่ง ถ่ายภาพหน้าจอ (Take Screenshot)",
        supportedTypeIdentifiers: ["public.image"]
    )
    var screenshot: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("แปลภาพ \(\.$screenshot) เป็นภาษาไทยทับตำแหน่งเดิม")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let session = try await FullScreenTranslationPipeline.translateImageData(screenshot.data)
        guard let jpegData = session.annotatedImage.jpegData(compressionQuality: 0.88) else {
            throw ScreenIntentError.invalidImage
        }
        let outputFile = IntentFile(
            data: jpegData,
            filename: "GameTranslate-TH.jpg",
            type: .jpeg
        )
        return .result(value: outputFile)
    }
}

/// Action 2: Translates the entire game screenshot in-place and opens GameTranslate directly
/// into the interactive Full-Screen Viewer (pinch-to-zoom, toggle original EN/TH, inspect card text).
struct OpenFullScreenTranslatedIntent: AppIntent {
    static var title: LocalizedStringResource = "เปิดภาพเกมแปลไทยเต็มจอในแอป"
    static var description = IntentDescription("แปลหน้าจอเกมทั้งหน้าแล้วเปิดหน้าจอเต็มในแอป GameTranslate เพื่อให้ซูมอ่านและสลับดูต้นฉบับได้")
    static var openAppWhenRun: Bool = true

    @Parameter(
        title: "ภาพหน้าจอเกม",
        description: "ภาพจากคำสั่ง ถ่ายภาพหน้าจอ (Take Screenshot)",
        supportedTypeIdentifiers: ["public.image"]
    )
    var screenshot: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("เปิดภาพแปลไทยเต็มจอจาก \(\.$screenshot)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let session = try await FullScreenTranslationPipeline.translateImageData(screenshot.data)
        FullScreenTranslationStore.shared.present(session)
        return .result()
    }
}
