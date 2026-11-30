import Foundation
import Vision
import CoreGraphics

struct OCRResult {
    let text: String
    let lineCount: Int
    let elapsedMs: Int
}

final class OCRService: Sendable {
    func recognizeEnglishText(
        fromJPEGData data: Data,
        mode: OCRSpeedMode,
        filterHUDNoise: Bool
    ) async throws -> OCRResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let start = Date()
                do {
                    let handler = VNImageRequestHandler(data: data, options: [:])
                    let result = try self.performOCR(
                        handler: handler,
                        mode: mode,
                        filterHUDNoise: filterHUDNoise,
                        start: start
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func recognizeEnglishText(
        fromCGImage cgImage: CGImage,
        mode: OCRSpeedMode,
        filterHUDNoise: Bool
    ) async throws -> OCRResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let start = Date()
                do {
                    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                    let result = try self.performOCR(
                        handler: handler,
                        mode: mode,
                        filterHUDNoise: filterHUDNoise,
                        start: start
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func performOCR(
        handler: VNImageRequestHandler,
        mode: OCRSpeedMode,
        filterHUDNoise: Bool,
        start: Date
    ) throws -> OCRResult {
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["en-US"]
        request.recognitionLevel = (mode == .accurate) ? .accurate : .fast
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.015

        try handler.perform([request])

        let observations = request.results ?? []
        let lines = assembleReadingOrderLines(
            observations: observations,
            filterHUDNoise: filterHUDNoise
        )
        let joined = lines.joined(separator: "\n")
        let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)

        return OCRResult(
            text: joined,
            lineCount: lines.count,
            elapsedMs: elapsedMs
        )
    }

    /// Groups Vision bounding boxes into reading order (top-to-bottom, left-to-right),
    /// merging segments on the same horizontal visual line.
    private func assembleReadingOrderLines(
        observations: [VNRecognizedTextObservation],
        filterHUDNoise: Bool
    ) -> [String] {
        struct TokenBox {
            let text: String
            let box: CGRect
        }

        let tokens: [TokenBox] = observations.compactMap { obs in
            guard let top = obs.topCandidates(1).first else { return nil }
            let clean = TextSimilarity.normalize(top.string)
            guard !clean.isEmpty else { return nil }
            guard top.confidence >= 0.30 else { return nil }
            return TokenBox(text: clean, box: obs.boundingBox)
        }

        guard !tokens.isEmpty else { return [] }

        // Vision boundingBox uses bottom-left origin: larger midY = higher on screen.
        let sortedByY = tokens.sorted { $0.box.midY > $1.box.midY }

        var rows: [[TokenBox]] = []
        for token in sortedByY {
            if let lastRow = rows.last, let anchor = lastRow.first {
                let tolerance = max(anchor.box.height, token.box.height) * 0.55
                if abs(anchor.box.midY - token.box.midY) <= tolerance {
                    rows[rows.count - 1].append(token)
                    continue
                }
            }
            rows.append([token])
        }

        var lines: [String] = []
        for row in rows {
            let ordered = row.sorted { $0.box.minX < $1.box.minX }
            let line = ordered.map(\.text).joined(separator: " ")
            if filterHUDNoise && TextSimilarity.isLikelyHUDNoise(line) {
                continue
            }
            lines.append(line)
        }

        return lines
    }
}
