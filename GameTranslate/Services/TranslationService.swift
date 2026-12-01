import Foundation
import CoreGraphics

enum TranslationError: LocalizedError {
    case missingAPIKey(String)
    case invalidEndpoint
    case httpError(Int, String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "ยังไม่ได้ใส่ API Key สำหรับ \(provider) (ตั้งค่าได้ในแท็บ ตั้งค่า)"
        case .invalidEndpoint:
            return "URL ของ API ไม่ถูกต้อง"
        case .httpError(let code, let detail):
            return "API ตอบกลับข้อผิดพลาด (\(code)): \(detail)"
        case .emptyResponse:
            return "ไม่ได้รับข้อความคำแปลจากเซิร์ฟเวอร์"
        }
    }
}

struct TranslationOutput: Sendable {
    let translatedText: String
    let fromCache: Bool
    let elapsedMs: Int
}

struct TranslatedTextBlock: Identifiable, Equatable, Sendable {
    let id: UUID
    let sourceEnglish: String
    let translatedThai: String
    /// Top-left normalized bounding box (0...1).
    let normalizedRect: CGRect
}

struct BatchTranslationOutput: Sendable {
    let blocks: [TranslatedTextBlock]
    let allFromCache: Bool
    let elapsedMs: Int
}

actor TranslationCache {
    private var storage: [String: String] = [:]
    private var order: [String] = []
    private let capacity: Int

    init(capacity: Int = 500) {
        self.capacity = capacity
    }

    func get(_ key: String) -> String? {
        guard let value = storage[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return value
    }

    func set(_ key: String, value: String) {
        if storage[key] == nil {
            order.append(key)
        }
        storage[key] = value
        while order.count > capacity, let oldest = order.first {
            order.removeFirst()
            storage.removeValue(forKey: oldest)
        }
    }

    func clear() {
        storage.removeAll()
        order.removeAll()
    }
}

final class TranslationService: Sendable {
    private let cache = TranslationCache(capacity: 500)
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 22
        self.session = URLSession(configuration: config)
    }

    func clearCache() async {
        await cache.clear()
    }

    private func makeCacheKey(text: String, settings: TranslatorSettings) -> String {
        let modelTag: String
        switch settings.provider {
        case .googleFree: modelTag = "gtx"
        case .gemini: modelTag = settings.geminiModel
        case .openAICompatible: modelTag = settings.openAIModel
        }
        return "\(settings.provider.rawValue)|\(modelTag)|\(TextSimilarity.comparisonKey(text))"
    }

    func translateEnglishToThai(
        text: String,
        settings: TranslatorSettings
    ) async throws -> TranslationOutput {
        let normalized = TextSimilarity.normalize(text)
        guard !normalized.isEmpty else {
            return TranslationOutput(translatedText: "", fromCache: false, elapsedMs: 0)
        }

        let start = Date()
        let cacheKey = makeCacheKey(text: normalized, settings: settings)
        if let cached = await cache.get(cacheKey) {
            return TranslationOutput(
                translatedText: cached,
                fromCache: true,
                elapsedMs: Int(Date().timeIntervalSince(start) * 1000)
            )
        }

        let translated: String
        switch settings.provider {
        case .googleFree:
            translated = try await translateViaGoogleFree(text: normalized)
        case .gemini:
            translated = try await translateViaGemini(text: normalized, settings: settings)
        case .openAICompatible:
            translated = try await translateViaOpenAICompatible(text: normalized, settings: settings)
        }

        let cleanResult = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanResult.isEmpty else {
            throw TranslationError.emptyResponse
        }

        await cache.set(cacheKey, value: cleanResult)
        return TranslationOutput(
            translatedText: cleanResult,
            fromCache: false,
            elapsedMs: Int(Date().timeIntervalSince(start) * 1000)
        )
    }

    /// Translates an array of OCR text blocks in ONE fast batched API call (with per-block LRU caching)
    /// for full-screen in-place overlay translation.
    func translateBlocks(
        _ blocks: [OCRTextBlock],
        settings: TranslatorSettings
    ) async throws -> BatchTranslationOutput {
        let start = Date()
        guard !blocks.isEmpty else {
            return BatchTranslationOutput(blocks: [], allFromCache: true, elapsedMs: 0)
        }

        var results = Array<String?>(repeating: nil, count: blocks.count)
        var uncachedIndices: [Int] = []
        var uncachedTexts: [String] = []

        for (index, block) in blocks.enumerated() {
            let clean = TextSimilarity.normalize(block.text)
            let key = makeCacheKey(text: clean, settings: settings)
            if let cached = await cache.get(key) {
                results[index] = cached
            } else {
                uncachedIndices.append(index)
                uncachedTexts.append(clean)
            }
        }

        let allFromCache = uncachedIndices.isEmpty

        if !uncachedTexts.isEmpty {
            let batchTranslated: [String]
            switch settings.provider {
            case .googleFree:
                batchTranslated = try await translateBatchViaGoogleFree(texts: uncachedTexts)
            case .gemini:
                batchTranslated = try await translateBatchViaGemini(texts: uncachedTexts, settings: settings)
            case .openAICompatible:
                batchTranslated = try await translateBatchViaOpenAICompatible(texts: uncachedTexts, settings: settings)
            }

            for (offset, originalIndex) in uncachedIndices.enumerated() {
                let translated = (offset < batchTranslated.count ? batchTranslated[offset] : uncachedTexts[offset])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let finalThai = translated.isEmpty ? uncachedTexts[offset] : translated
                results[originalIndex] = finalThai
                let key = makeCacheKey(text: uncachedTexts[offset], settings: settings)
                await cache.set(key, value: finalThai)
            }
        }

        let outputBlocks: [TranslatedTextBlock] = blocks.enumerated().map { idx, block in
            TranslatedTextBlock(
                id: block.id,
                sourceEnglish: block.text,
                translatedThai: results[idx] ?? block.text,
                normalizedRect: block.normalizedRect
            )
        }

        return BatchTranslationOutput(
            blocks: outputBlocks,
            allFromCache: allFromCache,
            elapsedMs: Int(Date().timeIntervalSince(start) * 1000)
        )
    }

    // MARK: - Prompt Builders (Game English -> Thai)

    private func buildGameSystemPrompt(settings: TranslatorSettings) -> String {
        var prompt = """
        You are a real-time video game translator converting English game dialogue, subtitles, card effects, menus, and UI labels into natural, concise Thai.
        Rules:
        1. Output ONLY the Thai translation. No explanations, no quotes, no markdown.
        2. Keep the translation concise so it fits cleanly inside game buttons and subtitle overlays.
        3. Preserve speaker names before a colon (e.g., "John: ...") when present.
        4. Fix obvious minor OCR typos automatically based on game context.
        5. Game context: \(settings.gameContextHint)
        """
        prompt += buildGlossarySuffix(settings: settings)
        return prompt
    }

    private func buildBatchSystemPrompt(settings: TranslatorSettings, count: Int) -> String {
        var prompt = """
        You are a video game UI & card translator converting English game UI labels, buttons, menus, and card effects into concise, natural Thai.
        Input is a JSON array of \(count) English strings detected from one game screenshot.
        Rules:
        1. Return ONLY a valid JSON array of EXACTLY \(count) Thai strings in the exact same order.
        2. No markdown code fences, no explanations, no extra keys.
        3. Keep UI button labels short so they fit nicely over the original button (e.g. "SHOP" -> "ร้านค้า", "BATTLE" -> "ต่อสู้", "Story" -> "เนื้อเรื่อง", "Daily Pack" -> "แพ็ครายวัน").
        4. For card effects or dialogue, translate naturally into clear Thai gaming terminology.
        5. Game context: \(settings.gameContextHint)
        """
        prompt += buildGlossarySuffix(settings: settings)
        return prompt
    }

    private func buildGlossarySuffix(settings: TranslatorSettings) -> String {
        let activeGlossary = settings.glossary.filter {
            !$0.source.trimmingCharacters(in: .whitespaces).isEmpty &&
            !$0.target.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard !activeGlossary.isEmpty else { return "" }
        let glossaryLines = activeGlossary.map { "- \($0.source) => \($0.target)" }.joined(separator: "\n")
        return "\nGlossary (always use these exact translations):\n\(glossaryLines)"
    }

    // MARK: - Batch Helpers

    private func translateBatchViaGoogleFree(texts: [String]) async throws -> [String] {
        // Flatten any internal newlines so each block maps to exactly one line
        let singleLineInputs = texts.map {
            $0.replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
        }
        let joined = singleLineInputs.joined(separator: "\n")
        let translatedJoined = try await translateViaGoogleFree(text: joined)

        let splitLines = translatedJoined
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        if splitLines.count == texts.count {
            return splitLines
        }

        // Safe fallback: translate individually if Google merged/split any line
        var individual: [String] = []
        individual.reserveCapacity(texts.count)
        for text in singleLineInputs {
            if let one = try? await translateViaGoogleFree(text: text), !one.isEmpty {
                individual.append(one)
            } else {
                individual.append(text)
            }
        }
        return individual
    }

    private func translateBatchViaGemini(texts: [String], settings: TranslatorSettings) async throws -> [String] {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationError.missingAPIKey("Gemini")
        }

        let model = settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-2.5-flash"
            : settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)"
        guard let url = URL(string: urlString) else {
            throw TranslationError.invalidEndpoint
        }

        let inputJSONData = try JSONSerialization.data(withJSONObject: texts)
        let inputJSONString = String(data: inputJSONData, encoding: .utf8) ?? "[]"

        let body: [String: Any] = [
            "system_instruction": [
                "parts": [["text": buildBatchSystemPrompt(settings: settings, count: texts.count)]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": inputJSONString]]
                ]
            ],
            "generationConfig": [
                "temperature": 0.15,
                "maxOutputTokens": 2048,
                "responseMimeType": "application/json"
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranslationError.httpError(http.statusCode, String(msg.prefix(160)))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw TranslationError.emptyResponse
        }

        let rawText = parts.compactMap { $0["text"] as? String }.joined()
        if let parsed = parseJSONStringArray(from: rawText), parsed.count == texts.count {
            return parsed
        }
        return try await translateBatchViaGoogleFree(texts: texts)
    }

    private func translateBatchViaOpenAICompatible(texts: [String], settings: TranslatorSettings) async throws -> [String] {
        let apiKey = settings.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationError.missingAPIKey("OpenAI-Compatible")
        }

        let base = settings.openAIBaseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw TranslationError.invalidEndpoint
        }

        let model = settings.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gpt-4o-mini"
            : settings.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let inputJSONData = try JSONSerialization.data(withJSONObject: texts)
        let inputJSONString = String(data: inputJSONData, encoding: .utf8) ?? "[]"

        let body: [String: Any] = [
            "model": model,
            "temperature": 0.15,
            "max_tokens": 2048,
            "messages": [
                ["role": "system", "content": buildBatchSystemPrompt(settings: settings, count: texts.count)],
                ["role": "user", "content": inputJSONString]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranslationError.httpError(http.statusCode, String(msg.prefix(160)))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw TranslationError.emptyResponse
        }

        if let parsed = parseJSONStringArray(from: content), parsed.count == texts.count {
            return parsed
        }
        return try await translateBatchViaGoogleFree(texts: texts)
    }

    private func parseJSONStringArray(from raw: String) -> [String]? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: "\n")
            let bodyLines = lines.dropFirst().dropLast()
            cleaned = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let start = cleaned.firstIndex(of: "["), let end = cleaned.lastIndex(of: "]"), start < end {
            cleaned = String(cleaned[start...end])
        }
        guard let data = cleaned.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return nil
        }
        return arr
    }

    // MARK: - Provider 1: Google Translate Free Endpoint (Zero-Config Quick Start)

    private func translateViaGoogleFree(text: String) async throws -> String {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "en"),
            URLQueryItem(name: "tl", value: "th"),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = components?.url else {
            throw TranslationError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TranslationError.httpError(http.statusCode, "Google Translate")
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = root.first as? [Any] else {
            throw TranslationError.emptyResponse
        }

        var parts: [String] = []
        for item in segments {
            if let pair = item as? [Any], let chunk = pair.first as? String {
                parts.append(chunk)
            }
        }
        return parts.joined()
    }

    // MARK: - Provider 2: Gemini API

    private func translateViaGemini(text: String, settings: TranslatorSettings) async throws -> String {
        let apiKey = settings.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationError.missingAPIKey("Gemini")
        }

        let model = settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-2.5-flash"
            : settings.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)"
        guard let url = URL(string: urlString) else {
            throw TranslationError.invalidEndpoint
        }

        let systemPrompt = buildGameSystemPrompt(settings: settings)
        let body: [String: Any] = [
            "system_instruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": text]]
                ]
            ],
            "generationConfig": [
                "temperature": 0.2,
                "maxOutputTokens": 512
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranslationError.httpError(http.statusCode, String(msg.prefix(160)))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw TranslationError.emptyResponse
        }

        let combined = parts.compactMap { $0["text"] as? String }.joined()
        return combined
    }

    // MARK: - Provider 3: OpenAI-Compatible Chat Completions API

    private func translateViaOpenAICompatible(text: String, settings: TranslatorSettings) async throws -> String {
        let apiKey = settings.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationError.missingAPIKey("OpenAI-Compatible")
        }

        let base = settings.openAIBaseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw TranslationError.invalidEndpoint
        }

        let model = settings.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gpt-4o-mini"
            : settings.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let body: [String: Any] = [
            "model": model,
            "temperature": 0.2,
            "max_tokens": 512,
            "messages": [
                ["role": "system", "content": buildGameSystemPrompt(settings: settings)],
                ["role": "user", "content": text]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TranslationError.httpError(http.statusCode, String(msg.prefix(160)))
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw TranslationError.emptyResponse
        }

        return content
    }
}
