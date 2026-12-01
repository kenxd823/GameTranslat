import Foundation
import CoreGraphics

/// Normalized rectangle (0.0 ... 1.0) in top-left origin coordinate space (UIKit/SwiftUI).
struct NormalizedRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let fullScreen = NormalizedRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
    static let bottomDialogue = NormalizedRect(x: 0.04, y: 0.65, width: 0.92, height: 0.32)
    static let lowerHalf = NormalizedRect(x: 0.02, y: 0.50, width: 0.96, height: 0.48)
    static let topBanner = NormalizedRect(x: 0.04, y: 0.05, width: 0.92, height: 0.30)
    static let centerDialog = NormalizedRect(x: 0.08, y: 0.25, width: 0.84, height: 0.50)

    var clamped: NormalizedRect {
        let clampedX = min(max(x, 0.0), 0.95)
        let clampedY = min(max(y, 0.0), 0.95)
        let clampedW = min(max(width, 0.05), 1.0 - clampedX)
        let clampedH = min(max(height, 0.05), 1.0 - clampedY)
        return NormalizedRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
    }
}

enum ROIPreset: String, Codable, CaseIterable, Identifiable {
    case bottomDialogue = "bottom_dialogue"
    case lowerHalf = "lower_half"
    case centerDialog = "center_dialog"
    case topBanner = "top_banner"
    case fullScreen = "full_screen"
    case custom = "custom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bottomDialogue: return "กล่องบทสนทนาด้านล่าง (แนะนำ)"
        case .lowerHalf: return "ครึ่งล่างของหน้าจอ"
        case .centerDialog: return "กลางหน้าจอ (Popup / Quest)"
        case .topBanner: return "แถบข้อความด้านบน"
        case .fullScreen: return "ทั้งหน้าจอ"
        case .custom: return "กำหนดเอง"
        }
    }

    var defaultRect: NormalizedRect {
        switch self {
        case .bottomDialogue: return .bottomDialogue
        case .lowerHalf: return .lowerHalf
        case .centerDialog: return .centerDialog
        case .topBanner: return .topBanner
        case .fullScreen: return .fullScreen
        case .custom: return .bottomDialogue
        }
    }
}

enum TranslationProviderType: String, Codable, CaseIterable, Identifiable {
    case googleFree = "google_free"
    case gemini = "gemini"
    case openAICompatible = "openai_compatible"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .googleFree: return "Google Translate (ฟรี ไม่ต้องใช้ API Key)"
        case .gemini: return "Gemini API (แปลเกมเป็นธรรมชาติที่สุด)"
        case .openAICompatible: return "OpenAI-Compatible (GPT / DeepSeek / Groq)"
        }
    }

    var shortName: String {
        switch self {
        case .googleFree: return "Google ฟรี"
        case .gemini: return "Gemini"
        case .openAICompatible: return "OpenAI-Compat"
        }
    }
}

enum OCRSpeedMode: String, Codable, CaseIterable, Identifiable {
    case accurate = "accurate"
    case fast = "fast"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .accurate: return "แม่นยำสูง (แนะนำสำหรับฟอนต์เกม)"
        case .fast: return "เร็วพิเศษ (ประหยัดแบต)"
        }
    }
}

enum PiPDisplayMode: String, Codable, CaseIterable, Identifiable {
    case subtitleCard = "subtitle_card"
    case fullScreenAnnotated = "full_screen_annotated"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .subtitleCard: return "กล่องซับไตเติล (อ่านบทสนทนา/ข้อความยาว)"
        case .fullScreenAnnotated: return "แปลทับตำแหน่งเดิมทั้งหน้าจอใน PiP"
        }
    }

    var shortName: String {
        switch self {
        case .subtitleCard: return "ซับไตเติล"
        case .fullScreenAnnotated: return "ทับภาพทั้งจอ"
        }
    }
}

enum PiPAspectPreset: String, Codable, CaseIterable, Identifiable {
    case wideBar = "wide_bar"
    case mediumCard = "medium_card"
    case tallBox = "tall_box"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wideBar: return "แถบซับไตเติลยาว (16:5)"
        case .mediumCard: return "การ์ดมาตรฐาน (16:8)"
        case .tallBox: return "กล่องเนื้อเรื่องยาว (16:10)"
        }
    }

    var pixelSize: CGSize {
        switch self {
        case .wideBar: return CGSize(width: 960, height: 300)
        case .mediumCard: return CGSize(width: 960, height: 480)
        case .tallBox: return CGSize(width: 960, height: 600)
        }
    }
}

struct GlossaryEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var source: String
    var target: String
}

struct TranslatorSettings: Codable, Equatable {
    // Capture & ROI (read by both Main App and Broadcast Extension)
    var roiPreset: ROIPreset = .bottomDialogue
    var customROI: NormalizedRect = .bottomDialogue
    var scanIntervalSeconds: Double = 1.0
    var frameDiffThreshold: Double = 0.012

    // OCR
    var ocrMode: OCRSpeedMode = .accurate
    var filterShortHUDNoise: Bool = true
    var textSimilarityThreshold: Double = 0.90

    // Translation
    var provider: TranslationProviderType = .googleFree
    var geminiAPIKey: String = ""
    var geminiModel: String = "gemini-2.5-flash"
    var openAIBaseURL: String = "https://api.openai.com/v1"
    var openAIAPIKey: String = ""
    var openAIModel: String = "gpt-4o-mini"
    var gameContextHint: String = "วิดีโอเกม RPG/Action แปลบทสนทนาเป็นภาษาไทยที่เป็นธรรมชาติ อ่านง่าย กระชับ"
    var glossary: [GlossaryEntry] = []

    // PiP Appearance
    var pipDisplayMode: PiPDisplayMode = .subtitleCard
    var pipAspect: PiPAspectPreset = .wideBar
    var pipFontSize: Double = 36.0
    var pipBackgroundOpacity: Double = 0.86
    var showOriginalEnglishInPiP: Bool = false

    var activeROI: NormalizedRect {
        switch roiPreset {
        case .custom:
            return customROI.clamped
        default:
            return roiPreset.defaultRect
        }
    }
}

final class SettingsStore {
    static let shared = SettingsStore()
    private let key = "game_translate_settings_v1"

    func load() -> TranslatorSettings {
        guard let data = AppConstants.sharedDefaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(TranslatorSettings.self, from: data) else {
            return TranslatorSettings()
        }
        return decoded
    }

    func save(_ settings: TranslatorSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            AppConstants.sharedDefaults.set(data, forKey: key)
            AppConstants.sharedDefaults.synchronize()
            DarwinNotifier.post(name: AppConstants.Notifications.settingsUpdated)
        }
    }
}
