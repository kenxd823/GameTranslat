import Foundation
import Vision
import CoreGraphics
import ImageIO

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
                    let aspect = Self.imageAspectRatio(fromData: data)
                    let handler = VNImageRequestHandler(data: data, options: [:])
                    let result = try self.performOCR(
                        handler: handler,
                        aspectRatio: aspect,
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
                    let aspect = CGFloat(max(1, cgImage.width)) / CGFloat(max(1, cgImage.height))
                    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                    let result = try self.performOCR(
                        handler: handler,
                        aspectRatio: aspect,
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

    private static func imageAspectRatio(fromData data: Data) -> CGFloat {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight] as? CGFloat,
              w > 0, h > 0 else {
            return 16.0 / 9.0
        }
        if let orientation = props[kCGImagePropertyOrientation] as? UInt32,
           orientation >= 5 && orientation <= 8 {
            return h / w
        }
        return w / h
    }

    private func performOCR(
        handler: VNImageRequestHandler,
        aspectRatio: CGFloat,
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
            aspectRatio: max(0.25, aspectRatio),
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

    /// Converts Vision observations into clean top-left normalized text blocks using
    /// true aspect-corrected pixel proportions.
    /// Keeps separate buttons/hotbar slots/HUD labels distinct while merging genuinely
    /// stacked multi-line sentences (such as tooltips, dialogue, and card effects).
    private func assembleSpatialBlocks(
        observations: [VNRecognizedTextObservation],
        aspectRatio: CGFloat,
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
                width: max(0.008, min(1.0 - vb.origin.x, vb.width)),
                height: max(0.008, min(1.0, vb.height))
            )
            rawLines.append(LineItem(text: clean, rect: topLeftRect, avgLineHeight: topLeftRect.height))
        }

        guard !rawLines.isEmpty else { return [] }

        // 2. Sort top-to-bottom, left-to-right
        rawLines.sort { lhs, rhs in
            let rowTol = min(lhs.avgLineHeight, rhs.avgLineHeight) * 0.55
            if abs(lhs.rect.midY - rhs.rect.midY) <= rowTol {
                return lhs.rect.minX < rhs.rect.minX
            }
            return lhs.rect.minY < rhs.rect.minY
        }

        // 3. Conservative aspect-corrected horizontal merge:
        // Vision already groups words in the same label/sentence.
        // Only merge two horizontal observations when they are practically touching
        // (<= 0.45x font height apart in true pixels) with matching font size.
        var horizontalMerged: [LineItem] = []
        for item in rawLines {
            if let lastIdx = horizontalMerged.indices.last {
                let prev = horizontalMerged[lastIdx]
                let refH = max(prev.avgLineHeight, item.avgLineHeight)
                let minH = max(0.001, min(prev.avgLineHeight, item.avgLineHeight))
                let sizeRatio = refH / minH
                let sameRow = abs(prev.rect.midY - item.rect.midY) <= refH * 0.45

                // Convert normalized X gap into units of line height using image aspectRatio
                let gapInHeightUnits = ((item.rect.minX - prev.rect.maxX) * aspectRatio) / refH

                if sameRow && sizeRatio <= 1.35 && gapInHeightUnits >= -0.35 && gapInHeightUnits <= 0.45 {
                    horizontalMerged[lastIdx].text += " " + item.text
                    horizontalMerged[lastIdx].rect = prev.rect.union(item.rect)
                    horizontalMerged[lastIdx].avgLineHeight = (prev.avgLineHeight + item.avgLineHeight) / 2.0
                    continue
                }
            }
            horizontalMerged.append(item)
        }

        // 4. Cluster genuinely stacked paragraph lines (tooltips, card effects, dialogue)
        // without gluing separate vertical HUD items or leaderboard rows together.
        var blocks: [LineItem] = []
        for line in horizontalMerged {
            var mergedIntoIndex: Int?
            for idx in blocks.indices.reversed() {
                let existing = blocks[idx]
                let verticalGap = line.rect.minY - existing.rect.maxY
                let refH = max(existing.avgLineHeight, line.avgLineHeight)
                let minH = max(0.001, min(existing.avgLineHeight, line.avgLineHeight))

                // Tight paragraph line spacing
                guard verticalGap >= -refH * 0.25 && verticalGap <= refH * 0.72 else {
                    continue
                }

                // Require closely matching font size
                let sizeRatio = refH / minH
                guard sizeRatio <= 1.38 else { continue }

                // Check horizontal overlap and aspect-corrected left alignment
                let overlapLeft = max(existing.rect.minX, line.rect.minX)
                let overlapRight = min(existing.rect.maxX, line.rect.maxX)
                let overlapW = max(0, overlapRight - overlapLeft)
                let minW = max(0.001, min(existing.rect.width, line.rect.width))
                let overlapRatio = overlapW / minW
                let leftDiffInHeightUnits = (abs(existing.rect.minX - line.rect.minX) * aspectRatio) / refH

                // Avoid merging two separate short single-word HUD tags unless very tightly stacked
                let bothShortSingleWord = !existing.text.contains(" ") && !line.text.contains(" ") && existing.text.count <= 10 && line.text.count <= 10
                if bothShortSingleWord && verticalGap > refH * 0.35 {
                    continue
                }

                if overlapRatio >= 0.50 || (overlapRatio >= 0.22 && leftDiffInHeightUnits <= 0.75) {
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
