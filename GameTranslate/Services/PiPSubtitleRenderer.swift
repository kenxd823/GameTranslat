import UIKit
import CoreMedia
import CoreVideo
import CoreGraphics

struct SubtitleRenderPayload {
    var thaiText: String
    var englishText: String?
    var statusBadge: String?
    var isError: Bool = false
}

/// Renders Thai game subtitles into a CVPixelBuffer -> CMSampleBuffer
/// ready for enqueueing into AVSampleBufferDisplayLayer inside Picture-in-Picture.
final class PiPSubtitleRenderer {
    func renderSampleBuffer(
        payload: SubtitleRenderPayload,
        settings: TranslatorSettings
    ) -> CMSampleBuffer? {
        let targetSize = settings.pipAspect.pixelSize
        let width = Int(targetSize.width)
        let height = Int(targetSize.height)

        guard let pixelBuffer = createPixelBuffer(width: width, height: height) else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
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

        // Flip to UIKit top-left coordinate system for easy attributed text drawing
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1.0, y: -1.0)

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        let canvasRect = CGRect(x: 0, y: 0, width: width, height: height)

        // Clear buffer first (CVPixelBuffer memory is not guaranteed zeroed)
        UIColor.black.setFill()
        UIRectFill(canvasRect)

        // Background card tint
        let bgAlpha = CGFloat(min(max(settings.pipBackgroundOpacity, 0.45), 1.0))
        UIColor(red: 0.08, green: 0.10, blue: 0.15, alpha: bgAlpha).setFill()
        UIRectFill(canvasRect)

        // Subtle inner border
        let borderRect = canvasRect.insetBy(dx: 8, dy: 8)
        let borderPath = UIBezierPath(roundedRect: borderRect, cornerRadius: 20)
        UIColor(white: 1.0, alpha: 0.12).setStroke()
        borderPath.lineWidth = 2
        borderPath.stroke()

        let padX: CGFloat = 34
        let padTop: CGFloat = 22
        let padBottom: CGFloat = 24
        var contentTop = padTop

        // Optional status badge in top-left corner
        if let badge = payload.statusBadge, !badge.isEmpty {
            let badgeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20, weight: .semibold),
                .foregroundColor: payload.isError
                    ? UIColor(red: 1.0, green: 0.45, blue: 0.45, alpha: 1.0)
                    : UIColor(red: 0.42, green: 0.85, blue: 1.0, alpha: 0.95)
            ]
            let badgeRect = CGRect(x: padX, y: contentTop, width: CGFloat(width) - padX * 2, height: 28)
            (badge as NSString).draw(in: badgeRect, withAttributes: badgeAttrs)
            contentTop += 32
        }

        // Optional original English line (compact, muted)
        if settings.showOriginalEnglishInPiP,
           let english = payload.englishText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !english.isEmpty {
            let enParagraph = NSMutableParagraphStyle()
            enParagraph.alignment = .left
            enParagraph.lineBreakMode = .byTruncatingTail

            let enAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .regular),
                .foregroundColor: UIColor(white: 0.78, alpha: 0.85),
                .paragraphStyle: enParagraph
            ]
            let enMaxH: CGFloat = 58
            let enRect = CGRect(x: padX, y: contentTop, width: CGFloat(width) - padX * 2, height: enMaxH)
            let measured = (english as NSString).boundingRect(
                with: CGSize(width: enRect.width, height: enMaxH),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: enAttrs,
                context: nil
            )
            (english as NSString).draw(
                with: CGRect(x: enRect.minX, y: enRect.minY, width: enRect.width, height: min(enMaxH, ceil(measured.height))),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: enAttrs,
                context: nil
            )
            contentTop += min(enMaxH, ceil(measured.height)) + 10
        }

        // Main Thai subtitle text with automatic font downscaling so long RPG dialogue fits cleanly
        let availableRect = CGRect(
            x: padX,
            y: contentTop,
            width: CGFloat(width) - padX * 2,
            height: max(40, CGFloat(height) - contentTop - padBottom)
        )

        let displayText = payload.thaiText.trimmingCharacters(in: .whitespacesAndNewlines)
        let preferredSize = CGFloat(min(max(settings.pipFontSize, 22), 54))
        let fittedFont = bestFittingFont(
            for: displayText,
            in: availableRect.size,
            maxFontSize: preferredSize,
            minFontSize: 20
        )

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 4

        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.75)
        shadow.shadowOffset = CGSize(width: 0, height: 2)
        shadow.shadowBlurRadius = 4

        let thaiAttrs: [NSAttributedString.Key: Any] = [
            .font: fittedFont,
            .foregroundColor: payload.isError ? UIColor(red: 1.0, green: 0.72, blue: 0.72, alpha: 1.0) : UIColor.white,
            .paragraphStyle: paragraph,
            .shadow: shadow
        ]

        let textBounds = (displayText as NSString).boundingRect(
            with: CGSize(width: availableRect.width, height: availableRect.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: thaiAttrs,
            context: nil
        )

        let drawHeight = min(availableRect.height, ceil(textBounds.height))
        let verticalOffset = max(0, (availableRect.height - drawHeight) / 2.0)
        let drawRect = CGRect(
            x: availableRect.minX,
            y: availableRect.minY + verticalOffset,
            width: availableRect.width,
            height: drawHeight
        )

        (displayText as NSString).draw(
            with: drawRect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: thaiAttrs,
            context: nil
        )

        return makeSampleBuffer(from: pixelBuffer)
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
        paragraph.lineSpacing = 4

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
            current -= 2
        }
        return UIFont.systemFont(ofSize: minFontSize, weight: .bold)
    }

    private func createPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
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
        guard status == kCVReturnSuccess else { return nil }
        return pixelBuffer
    }

    private func makeSampleBuffer(from pixelBuffer: CVPixelBuffer) -> CMSampleBuffer? {
        var formatDescription: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDescription
        )
        guard fmtStatus == noErr, let formatDesc = formatDescription else {
            return nil
        }

        var timingInfo = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDesc,
            sampleTiming: &timingInfo,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let buffer = sampleBuffer else {
            return nil
        }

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
}
