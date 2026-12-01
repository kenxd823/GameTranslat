import Foundation
import Vision
import CoreGraphics

/// A detected text block in top-left normalized coordinates (0.0 ... 1.0)
/// ready for in-place overlay rendering over game screenshots or live frames.
struct OCRTextBlock: Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    /// Normalized rectangle with top-left origin (UIKit/SwiftUI coordinate space).
    let normalizedRect: CGRect

    init(id: UUID = UUID(), text: String, normalizedRect: CGRect) {
        self.id = id
        self.text = text
        self.normalizedRect = normalizedRect
    }
}

struct OCRResult: Sendable {
    let text: String
    let blocks: [OCRTextBlock]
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
        request.minimumTextHeight = 0.012

        try handler.perform([request])

        let observations = request.results ?? []
        let blocks = assembleSpatialBlocks(
            observations: observations,
            filterHUDNoise: filterHUDNoise
        )
        let joined = blocks.map(\.text).joined(separator: "\n")
        let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)

        return OCRResult(
            text: joined,
            blocks: blocks,
            lineCount: blocks.count,
            elapsedMs: elapsedMs
        )
    }

    /// Converts Vision observations into clean top-left normalized text blocks.
    /// Keeps separate buttons/labels distinct while merging vertically adjacent,
    /// horizontally aligned lines (such as card effects & dialogue paragraphs)
    /// into a single coherent block for natural Thai translation.
    private func assembleSpatialBlocks(
        observations: [VNRecognizedTextObservation],
        filterHUDNoise: Bool
    ) -> [OCRTextBlock] {
        struct LineItem {
            var text: String
            /// Top-left normalized rect (0...1)
            var rect: CGRect
            var avgLineHeight: CGFloat
        }

        // 1. Convert Vision bottom-left rects -> top-left rects and filter noise
        var rawLines: [LineItem] = []
        for obs in observations {
            guard let top = obs.topCandidates(1).first else { continue }
            guard top.confidence >= 0.30 else { continue }
            let clean = TextSimilarity.normalize(top.string)
            guard !clean.isEmpty else { continue }
            if filterHUDNoise && TextSimilarity.isLikelyHUDNoise(clean) {
                continue
            }

            let vb = obs.boundingBox
            let topLeftRect = CGRect(
                x: max(0, min(1, vb.origin.x)),
                y: max(0, min(1, 1.0 - vb.origin.y - vb.height)),
                width: max(0.01, min(1.0 - vb.origin.x, vb.width)),
                height: max(0.01, min(1.0, vb.height))
            )
            rawLines.append(LineItem(text: clean, rect: topLeftRect, avgLineHeight: topLeftRect.height))
        }

        guard !rawLines.isEmpty else { return [] }

        // 2. Sort top-to-bottom, left-to-right
        rawLines.sort { lhs, rhs in
            let rowTol = min(lhs.avgLineHeight, rhs.avgLineHeight) * 0.6
            if abs(lhs.rect.midY - rhs.rect.midY) <= rowTol {
                return lhs.rect.minX < rhs.rect.minX
            }
            return lhs.rect.minY < rhs.rect.minY
        }

        // 3. Merge adjacent segments on the exact same horizontal line if very close horizontally
        var horizontalMerged: [LineItem] = []
        for item in rawLines {
            if let lastIdx = horizontalMerged.indices.last {
                let prev = horizontalMerged[lastIdx]
                let sameRow = abs(prev.rect.midY - item.rect.midY) <= max(prev.avgLineHeight, item.avgLineHeight) * 0.55
                let horizontalGap = item.rect.minX - prev.rect.maxX
                let maxInlineGap = max(prev.avgLineHeight, item.avgLineHeight) * 1.4
                if sameRow && horizontalGap >= -0.02 && horizontalGap <= maxInlineGap {
                    horizontalMerged[lastIdx].text += " " + item.text
                    horizontalMerged[lastIdx].rect = prev.rect.union(item.rect)
                    horizontalMerged[lastIdx].avgLineHeight = (prev.avgLineHeight + item.avgLineHeight) / 2.0
                    continue
                }
            }
            horizontalMerged.append(item)
        }

        // 4. Cluster vertically adjacent paragraph lines (like card effects or multi-line buttons)
        var blocks: [LineItem] = []
        for line in horizontalMerged {
            var mergedIntoIndex: Int?
            for idx in blocks.indices.reversed() {
                let existing = blocks[idx]
                let verticalGap = line.rect.minY - existing.rect.maxY
                let refH = max(existing.avgLineHeight, line.avgLineHeight)

                // Must be directly below existing block within ~1.05x line height
                guard verticalGap >= -refH * 0.35 && verticalGap <= refH * 1.05 else {
                    continue
                }

                // Similar font size (avoids merging giant title into tiny body text)
                let sizeRatio = max(existing.avgLineHeight, line.avgLineHeight) / max(0.001, min(existing.avgLineHeight, line.avgLineHeight))
                guard sizeRatio <= 1.75 else { continue }

                // Significant horizontal overlap OR left-edge alignment
                let overlapLeft = max(existing.rect.minX, line.rect.minX)
                let overlapRight = min(existing.rect.maxX, line.rect.maxX)
                let overlapW = max(0, overlapRight - overlapLeft)
                let minW = max(0.001, min(existing.rect.width, line.rect.width))
                let overlapRatio = overlapW / minW
                let leftAligned = abs(existing.rect.minX - line.rect.minX) <= refH * 1.2

                if overlapRatio >= 0.45 || (overlapRatio >= 0.2 && leftAligned) {
                    mergedIntoIndex = idx
                    break
                }
            }

            if let idx = mergedIntoIndex {
                blocks[idx].text += " " + line.text
                blocks[idx].rect = blocks[idx].rect.union(line.rect)
                blocks[idx].avgLineHeight = (blocks[idx].avgLineHeight + line.avgLineHeight) / 2.0
            } else {
                blocks.append(line)
            }
        }

        return blocks.map {
            OCRTextBlock(text: $0.text, normalizedRect: $0.rect)
        }
    }
}
