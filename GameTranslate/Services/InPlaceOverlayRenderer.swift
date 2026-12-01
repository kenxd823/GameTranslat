import UIKit
import CoreGraphics
import CoreMedia
import CoreVideo

extension UIImage {
    /// Normalizes EXIF imageOrientation to `.up` so Vision OCR bounding boxes
    /// and CoreGraphics overlay coordinates always match 1:1 (critical for landscape screenshots).
    func normalizedUpImage() -> UIImage {
        if imageOrientation == .up {
            return self
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            self.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// Draws Thai translations directly over their original English bounding boxes
/// on a full game screenshot or live broadcast frame.
final class InPlaceOverlayRenderer: Sendable {
    /// Renders an annotated UIImage with crisp Thai overlay boxes placed over every detected English block.
    func renderAnnotatedImage(
        baseImage: UIImage,
        blocks: [TranslatedTextBlock],
        maxLongestSide: CGFloat = 1440
    ) -> UIImage {
        let originalSize = baseImage.size
        guard originalSize.width > 16, originalSize.height > 16 else { return baseImage }

        let longest = max(originalSize.width, originalSize.height)
        let scale = longest > maxLongestSide ? (maxLongestSide / longest) : 1.0
        let canvasSize = CGSize(
            width: floor(originalSize.width * scale),
            height: floor(originalSize.height * scale)
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        return renderer.image { _ in
            // 1. Draw properly oriented original game screenshot
            baseImage.draw(in: CGRect(origin: .zero, size: canvasSize))

            // 2. Draw Thai pill overlay directly over each detected block
            for block in blocks {
                let text = block.translatedThai.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }

                let rawRect = CGRect(
                    x: block.normalizedRect.origin.x * canvasSize.width,
                    y: block.normalizedRect.origin.y * canvasSize.height,
                    width: block.normalizedRect.width * canvasSize.width,
                    height: block.normalizedRect.height * canvasSize.height
                )

                // Expand slightly so original English text is cleanly masked without bleeding into neighboring slots
                let padX = max(3, min(9, rawRect.height * 0.16))
                let padY = max(3, min(8, rawRect.height * 0.14))
                var boxRect = rawRect.insetBy(dx: -padX, dy: -padY)

                // Ensure minimum readable size for tiny UI labels without colliding with adjacent hotbar items
                if boxRect.width < 38 {
                    let delta = (38 - boxRect.width) / 2
                    boxRect = boxRect.insetBy(dx: -delta, dy: 0)
                }
                if boxRect.height < 22 {
                    let delta = (22 - boxRect.height) / 2
                    boxRect = boxRect.insetBy(dx: 0, dy: -delta)
                }

                // Clamp inside canvas
                boxRect.origin.x = max(2, min(canvasSize.width - boxRect.width - 2, boxRect.origin.x))
                boxRect.origin.y = max(2, min(canvasSize.height - boxRect.height - 2, boxRect.origin.y))
                boxRect.size.width = min(boxRect.width, canvasSize.width - 4)
                boxRect.size.height = min(boxRect.height, canvasSize.height - 4)

                let cornerRadius = min(10, boxRect.height * 0.28)
                let pillPath = UIBezierPath(roundedRect: boxRect, cornerRadius: cornerRadius)

                UIColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 0.90).setFill()
                pillPath.fill()

                UIColor(red: 0.35, green: 0.78, blue: 1.0, alpha: 0.45).setStroke()
                pillPath.lineWidth = 1.5
                pillPath.stroke()

                // Auto-fit Thai text cleanly inside boxRect
                let insetRect = boxRect.insetBy(dx: 5, dy: 3)
                let maxFont = min(44, max(15, insetRect.height * 0.72))
                let fittedFont = bestFittingFont(
                    for: text,
                    in: insetRect.size,
                    maxFontSize: maxFont,
                    minFontSize: 10
                )

                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                paragraph.lineBreakMode = .byWordWrapping
                paragraph.lineSpacing = 1.5

                let shadow = NSShadow()
                shadow.shadowColor = UIColor.black.withAlphaComponent(0.7)
                shadow.shadowOffset = CGSize(width: 0, height: 1)
                shadow.shadowBlurRadius = 2

                let attrs: [NSAttributedString.Key: Any] = [
                    .font: fittedFont,
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: paragraph,
                    .shadow: shadow
                ]

                let measured = (text as NSString).boundingRect(
                    with: CGSize(width: insetRect.width, height: insetRect.height),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attrs,
                    context: nil
                )
                let drawH = min(insetRect.height, ceil(measured.height))
                let offsetY = max(0, (insetRect.height - drawH) / 2.0)
                let textRect = CGRect(
                    x: insetRect.minX,
                    y: insetRect.minY + offsetY,
                    width: insetRect.width,
                    height: drawH
                )

                (text as NSString).draw(
                    with: textRect,
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: attrs,
                    context: nil
                )
            }
        }
    }

    /// Converts an annotated UIImage into a widescreen 960x540 CMSampleBuffer for display inside PiP.
    func makePiPSampleBuffer(
        from annotatedImage: UIImage,
        badge: String?
    ) -> CMSampleBuffer? {
        let width = 960
        let height = 540
        let canvasRect = CGRect(x: 0, y: 0, width: width, height: height)

        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1.0, y: -1.0)
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1.0).setFill()
        UIRectFill(canvasRect)

        // Aspect-fit the annotated game image cleanly into 960x540
        let imgSize = annotatedImage.size
        if imgSize.width > 0 && imgSize.height > 0 {
            let scale = min(CGFloat(width) / imgSize.width, CGFloat(height) / imgSize.height)
            let drawW = imgSize.width * scale
            let drawH = imgSize.height * scale
            let drawRect = CGRect(
                x: (CGFloat(width) - drawW) / 2.0,
                y: (CGFloat(height) - drawH) / 2.0,
                width: drawW,
                height: drawH
            )
            annotatedImage.draw(in: drawRect)
        }

        // Small translucent live badge at top-left
        if let badge = badge, !badge.isEmpty {
            let badgeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let measured = (badge as NSString).size(withAttributes: badgeAttrs)
            let pillRect = CGRect(x: 12, y: 10, width: measured.width + 18, height: measured.height + 8)
            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: 8)
            UIColor.black.withAlphaComponent(0.72).setFill()
            pillPath.fill()
            (badge as NSString).draw(at: CGPoint(x: pillRect.minX + 9, y: pillRect.minY + 4), withAttributes: badgeAttrs)
        }

        var formatDescription: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            formatDescriptionOut: &formatDescription
        )
        guard fmtStatus == noErr, let formatDesc = formatDescription else { return nil }

        var timingInfo = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            formatDescription: formatDesc,
            sampleTiming: &timingInfo,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let buffer = sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let rawDict = CFArrayGetValueAtIndex(attachments, 0)
            let dict = unsafeBitCast(rawDict, to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return buffer
    }

    private func bestFittingFont(
        for text: String,
        in size: CGSize,
        maxFontSize: CGFloat,
        minFontSize: CGFloat
    ) -> UIFont {
        var current = maxFontSize
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 1.5

        while current > minFontSize {
            let font = UIFont.systemFont(ofSize: current, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .paragraphStyle: paragraph
            ]
            let measured = (text as NSString).boundingRect(
                with: CGSize(width: size.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs,
                context: nil
            )
            if ceil(measured.height) <= size.height {
                return font
            }
            current -= 1.5
        }
        return UIFont.systemFont(ofSize: minFontSize, weight: .bold)
    }
}
