import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Vision
public import VisionNativeCore

/// The text of a receipt, read on this Mac: a PDF's own text, else what Apple's text recognition
/// sees in the picture.
public enum ReceiptTextReader: Sendable {
    /// The amount and the date are on the first pages of an invoice.
    private nonisolated static let pageLimit = 3
    /// Enough to read a long receipt photographed whole.
    private nonisolated static let pixelLimit = 4096

    @concurrent public nonisolated static func lines(in file: AttachmentUpload) async -> [ReceiptLine] {
        guard let document = PDFDocument(data: file.data) else {
            guard let picture = picture(file.data) else { return [] }
            return await recognize(picture, page: 0)
        }
        var lines: [ReceiptLine] = []
        for index in 0..<min(document.pageCount, pageLimit) {
            guard let page = document.page(at: index) else { continue }
            let own = text(of: page, index: index)
            if own.isEmpty, let picture = picture(of: page) {
                lines += await recognize(picture, page: index)
            } else {
                lines += own
            }
        }
        return lines
    }

    private nonisolated static func recognize(_ picture: CGImage, page: Int) async -> [ReceiptLine] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        // Correcting towards dictionary words changes names and numbers.
        request.usesLanguageCorrection = false
        guard let found = try? await request.perform(on: picture) else { return [] }
        return found.compactMap { piece in
            guard let text = piece.topCandidates(1).first?.string else { return nil }
            let place = piece.boundingBox.cgRect
            return ReceiptLine(
                text, middle: Double(page) + 1 - Double(place.midY), height: Double(place.height),
                left: Double(place.minX))
        }
    }

    // MARK: PDF

    /// The text a PDF carries; none when the page is a scan.
    private nonisolated static func text(of page: PDFPage, index: Int) -> [ReceiptLine] {
        let box = page.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0, let all = page.selection(for: box) else { return [] }
        return all.selectionsByLine().compactMap { line in
            guard let text = line.string, text.contains(where: { !$0.isWhitespace }) else { return nil }
            let place = line.bounds(for: page)
            return ReceiptLine(
                text, middle: Double(index) + Double((box.maxY - place.midY) / box.height),
                height: Double(place.height / box.height), left: Double((place.minX - box.minX) / box.width))
        }
    }

    private nonisolated static func picture(of page: PDFPage) -> CGImage? {
        let box = page.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = min(3, CGFloat(pixelLimit) / max(box.width, box.height))
        let size = CGSize(width: box.width * scale, height: box.height * scale)
        return page.thumbnail(of: size, for: .cropBox).cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    // MARK: Picture

    /// The picture upright, at most `pixelLimit` wide or high.
    private nonisolated static func picture(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
            ] as CFDictionary)
    }
}
