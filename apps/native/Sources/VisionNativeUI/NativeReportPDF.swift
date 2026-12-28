import AppKit
import CoreGraphics
import CoreText
public import Foundation
public import VisionNativeCore

/// Draws a report as an A4 PDF with Core Graphics and the system font. The text can be selected and
/// searched, the chapters are in the outline, and the parts are tagged for VoiceOver.
public nonisolated enum NativeReportPDF {
    enum Failure: LocalizedError {
        case notDrawn

        var errorDescription: String? { AuthoredTexts.shown("The report could not be drawn as a PDF.") }
    }

    /// The `NativeReportPDFRenderer` of the app. It draws away from the main thread.
    @concurrent public static func data(for document: NativeReportDocument, language: NativeLanguage) async throws -> Data {
        let strings = CatalogStrings(language: language)
        let layout = NativeReportLayout(strings: strings, measuring: NativeReportFonts())
        let pages = layout.pages(of: document)
        try Task.checkCancellation()
        return try draw(pages, title: pages.first?.title ?? document.filename, palette: document.palette, language: language)
    }

    /// A4 in points.
    static let pageSize = CGSize(width: 595.28, height: 841.89)
    private static let scale = pageSize.width / NativeReportLayout.pageWidth

    private static func draw(
        _ pages: [NativeReportPage], title: String, palette: NativeReportPalette, language: NativeLanguage
    ) throws -> Data {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let info: [CFString: String] = [kCGPDFContextTitle: title, kCGPDFContextCreator: "Vision"]
        guard let consumer = CGDataConsumer(data: data),
            let context = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary)
        else { throw Failure.notDrawn }
        let canvas = NativeReportCanvas(context: context, palette: palette, language: language)
        for page in pages {
            try Task.checkCancellation()
            context.beginPDFPage(nil)
            context.translateBy(x: 0, y: pageSize.height)
            context.scaleBy(x: scale, y: -scale)
            for mark in page.marks { canvas.draw(mark) }
            context.endPDFPage()
        }
        // lint:allow explicit-any Core Graphics takes the outline as an untyped dictionary
        let chapters: [[CFString: Any]] = pages.enumerated().compactMap { index, page in
            guard let title = page.title else { return nil }
            return [kCGPDFOutlineTitle: title, kCGPDFOutlineDestination: index + 1]
        }
        // The root has no title: Core Graphics drops an outline whose root has one.
        // lint:allow explicit-any Core Graphics takes the outline as an untyped dictionary
        let outline: [CFString: Any] = [kCGPDFOutlineChildren: chapters]
        CGPDFContextSetOutline(context, outline as CFDictionary)
        context.closePDF()
        guard data.length > 0 else { throw Failure.notDrawn }
        return data as Data
    }
}

/// Draws marks on a page whose places count from the top left.
private nonisolated struct NativeReportCanvas {
    let context: CGContext
    let palette: NativeReportPalette
    let language: NativeLanguage
    private let fonts = NativeReportFonts()

    init(context: CGContext, palette: NativeReportPalette, language: NativeLanguage) {
        self.context = context
        self.palette = palette
        self.language = language
    }

    func draw(_ mark: NativeReportMark) {
        switch mark {
        case .box(let frame, let shade, let radius):
            guard frame.width > 0, frame.height > 0 else { return }
            let radius = min(radius, frame.width / 2, frame.height / 2)
            context.setFillColor(color(shade))
            context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        case .path(let points, let shade, let width):
            context.setStrokeColor(color(shade))
            context.setLineWidth(width)
            context.setLineJoin(.round)
            context.addLines(between: points)
            context.strokePath()
        case .dot(let center, let shade, let radius):
            context.setFillColor(color(shade))
            context.fillEllipse(
                in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        case .text(let line): draw(line)
        case .open(let tag, let description):
            var properties: [CFString: String] = [:]
            if let description {
                properties[(tag == .figure ? CGPDFTagProperty.alternativeText : .titleText).rawValue] = description
            }
            if tag == .chapter { properties[CGPDFTagProperty.languageText.rawValue] = language.rawValue }
            CGPDFContextBeginTag(context, Self.type(of: tag), properties as CFDictionary)
        case .close: CGPDFContextEndTag(context)
        }
    }

    private func draw(_ line: NativeReportLine) {
        let text = fonts.line(line.text, line.style)
        let x =
            switch line.side {
            case .left: line.x
            case .middle: line.x - NativeReportFonts.width(text) / 2
            case .right: line.x - NativeReportFonts.width(text)
            }
        context.setFillColor(color(line.shade))
        // The page is upside down for Core Text, whose letters stand on a baseline.
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: x, y: line.baseline)
        CTLineDraw(text, context)
    }

    private func color(_ shade: NativeReportShade) -> CGColor {
        let rgb = palette.color(shade.ink).rgb
        return CGColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: shade.opacity)
    }

    private static func type(of tag: NativeReportTag) -> CGPDFTagType {
        switch tag {
        case .chapter: .section
        case .title: .header1
        case .heading: .header2
        case .paragraph: .paragraph
        case .table: .table
        case .row: .tableRow
        case .headCell: .tableHeaderCell
        case .cell: .tableDataCell
        case .figure: .figure
        case .decoration: .nonStructure
        }
    }
}

/// The system font as the report sets it, and how wide its texts are.
nonisolated struct NativeReportFonts: NativeReportTextMeasuring {
    func width(_ text: String, _ style: NativeReportTextStyle) -> Double { Self.width(line(text, style)) }

    func charactersFitting(_ text: String, _ style: NativeReportTextStyle, width: Double) -> Int {
        let typesetter = CTTypesetterCreateWithAttributedString(attributed(text, style))
        let end = String.Index(utf16Offset: CTTypesetterSuggestLineBreak(typesetter, 0, width), in: text)
        return text.distance(from: text.startIndex, to: min(end, text.endIndex))
    }

    func line(_ text: String, _ style: NativeReportTextStyle) -> CTLine {
        CTLineCreateWithAttributedString(attributed(text, style))
    }

    static func width(_ line: CTLine) -> Double { CTLineGetTypographicBounds(line, nil, nil, nil) }

    private func attributed(_ text: String, _ style: NativeReportTextStyle) -> NSAttributedString {
        let weight: NSFont.Weight =
            switch style.weight {
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            }
        let font =
            style.hasEvenDigits
            ? NSFont.monospacedDigitSystemFont(ofSize: style.size, weight: weight)
            : NSFont.systemFont(ofSize: style.size, weight: weight)
        return NSAttributedString(
            string: text,
            attributes: [
                .font: font, .kern: style.tracking * style.size,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ])
    }
}
