import Foundation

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

struct TranslationOutput {
    let translatedText: String
    let fromCache: Bool
    let elapsedMs: Int
}

actor TranslationCache {
    private var storage: [String: String] = [:]
    private var order: [String] = []
    private let capacity: Int

    init(capacity: Int = 300) {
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

final class TranslationService {
    private let cache = TranslationCache(capacity: 300)
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        self.session = URLSession(configuration: config)
    }

    func clearCache() async {
        await cache.clear()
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
        let cacheKey = "\(settings.provider.rawValue)|\(settings.geminiModel)|\(TextSimilarity.comparisonKey(normalized))"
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

    // MARK: - Prompt Builder (Game English -> Thai)

    private func buildGameSystemPrompt(settings: TranslatorSettings) -> String {
        var prompt = """
        You are a real-time video game translator converting English game dialogue, subtitles, menus, and UI text into natural, concise Thai.
        Rules:
        1. Output ONLY the Thai translation. No explanations, no quotes, no markdown.
        2. Keep the translation concise so it fits cleanly in a floating PiP subtitle overlay.
        3. Preserve speaker names before a colon (e.g., "John: ...") when present.
        4. Fix obvious minor OCR typos automatically based on game context.
        5. Game context: \(settings.gameContextHint)
        """

        let activeGlossary = settings.glossary.filter {
            !$0.source.trimmingCharacters(in: .whitespaces).isEmpty &&
            !$0.target.trimmingCharacters(in: .whitespaces).isEmpty
        }
        if !activeGlossary.isEmpty {
            let glossaryLines = activeGlossary.map { "- \($0.source) => \($0.target)" }.joined(separator: "\n")
            prompt += "\nGlossary (always use these exact translations):\n\(glossaryLines)"
        }
        return prompt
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

        // Response structure: [[["translated segment", "source", ...], ...], ...]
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
