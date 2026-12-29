import CoreText
import Foundation
import PDFKit
import UIKit
import zlib

enum OfficeConversionError: LocalizedError {
    case unsupported(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let message), .failed(let message): return message
        }
    }
}

/// Offline conversion of WPS / Microsoft Office documents into a PDF that the
/// notebook editor can open as an annotatable background.
///
/// - `.docx` / `.wps` (zip based): rendered with the bundled docx-preview engine when
///   available, otherwise reduced to text and laid out with CoreText.
/// - `.xlsx` / `.et`: every sheet becomes one PDF page, cells are tab separated.
/// - `.pptx` / `.dps`: every slide becomes one PDF page.
/// - `.txt` / `.md`: plain text.
///
/// Legacy binary formats (`.doc`, `.xls`, `.ppt`) and OLE based `.wps` files cannot be
/// read offline; the caller shows a clear message asking for a PDF export instead.
enum OfficeConversion {
    static let richTextExtensions: Set<String> = ["docx", "wps"]
    static let spreadsheetExtensions: Set<String> = ["xlsx", "et"]
    static let slideExtensions: Set<String> = ["pptx", "dps"]
    static let plainExtensions: Set<String> = ["txt", "md", "markdown"]
    static let legacyExtensions: Set<String> = ["doc", "xls", "ppt"]

    static let allExtensions: Set<String> =
        richTextExtensions.union(spreadsheetExtensions).union(slideExtensions)
            .union(plainExtensions).union(legacyExtensions)

    static func canConvert(_ url: URL) -> Bool {
        allExtensions.contains(url.pathExtension.lowercased())
    }

    @MainActor
    static func convertToPDF(at sourceURL: URL) async throws -> URL {
        let ext = sourceURL.pathExtension.lowercased()
        let data = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        guard !data.isEmpty else { throw OfficeConversionError.failed("文件是空的。") }

        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkFlow-\(UUID().uuidString).pdf")

        if legacyExtensions.contains(ext) {
            throw OfficeConversionError.unsupported(
                "旧版 .\(ext) 是二进制格式，无法离线转换。请在 WPS 里另存为 PDF 或 DOCX 后再导入。"
            )
        }

        if plainExtensions.contains(ext) {
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            try writeTextPDF(pages: [text], to: output)
            return output
        }

        let looksLikeZIP = data.count > 4 && data[0] == 0x50 && data[1] == 0x4B
        if richTextExtensions.contains(ext) { return try await convertWord(data: data, isZIP: looksLikeZIP, output: output) }
        if spreadsheetExtensions.contains(ext) { return try convertSpreadsheet(data: data, isZIP: looksLikeZIP, output: output) }
        if slideExtensions.contains(ext) { return try convertSlides(data: data, isZIP: looksLikeZIP, output: output) }

        throw OfficeConversionError.unsupported("暂不支持 .\(ext) 文件。")
    }

    // MARK: - Word

    @MainActor
    private static func convertWord(data: Data, isZIP: Bool, output: URL) async throws -> URL {
        guard isZIP else {
            throw OfficeConversionError.unsupported(
                "这个文件不是可读取的 DOCX 结构（可能是旧版 WPS/DOC 格式）。请在 WPS 里另存为 PDF 后再导入。"
            )
        }

        // 1. Best effort: full layout rendering through the bundled docx-preview engine.
        if let pdfData = try? await DOCXPreviewPDFSession().renderWithBundledScripts(docxData: data) {
            try pdfData.write(to: output, options: .atomic)
            return output
        }

        // 2. Fallback: extract body text and lay it out as clean pages.
        let text = try extractWordText(data: data)
        try writeTextPDF(pages: [text], to: output)
        return output
    }

    private static func extractWordText(data: Data) throws -> String {
        let archive = try OfficeZIPReader(data: data)
        let xml = try archive.data(forEntryNamed: "word/document.xml")
        let text = try OfficeWordTextParser.parse(xml: xml)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw OfficeConversionError.failed("文档里没有可读的文字内容。")
        }
        return text
    }

    // MARK: - Spreadsheet

    private static func convertSpreadsheet(data: Data, isZIP: Bool, output: URL) throws -> URL {
        guard isZIP else {
            throw OfficeConversionError.unsupported("旧版表格二进制格式无法离线转换，请另存为 PDF 或 XLSX。")
        }
        let archive = try OfficeZIPReader(data: data)
        let names = try archive.entryNames()

        var shared: [String] = []
        if let sharedData = try? archive.data(forEntryNamed: "xl/sharedStrings.xml") {
            shared = (try? SharedStringParser.parse(xml: sharedData)) ?? []
        }

        let sheets = names
            .filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { trailingNumber(in: $0) < trailingNumber(in: $1) }
        guard !sheets.isEmpty else { throw OfficeConversionError.failed("表格里没有找到工作表。") }

        var pages: [String] = []
        for sheet in sheets {
            let xml = try archive.data(forEntryNamed: sheet)
            let rows = try SpreadsheetParser.parse(xml: xml, sharedStrings: shared)
            let body = rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
            pages.append(body.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard pages.contains(where: { !$0.isEmpty }) else {
            throw OfficeConversionError.failed("表格里没有可读的内容。")
        }
        try writeTextPDF(pages: pages, to: output)
        return output
    }

    // MARK: - Slides

    private static func convertSlides(data: Data, isZIP: Bool, output: URL) throws -> URL {
        guard isZIP else {
            throw OfficeConversionError.unsupported("旧版演示文稿二进制格式无法离线转换，请另存为 PDF 或 PPTX。")
        }
        let archive = try OfficeZIPReader(data: data)
        let names = try archive.entryNames()
        let slides = names
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { trailingNumber(in: $0) < trailingNumber(in: $1) }
        guard !slides.isEmpty else { throw OfficeConversionError.failed("演示文稿里没有找到幻灯片。") }

        var pages: [String] = []
        for slide in slides {
            let xml = try archive.data(forEntryNamed: slide)
            let text = (try? SlideTextParser.parse(xml: xml)) ?? ""
            pages.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        try writeTextPDF(pages: pages, to: output)
        return output
    }

    // MARK: - Text -> PDF

    /// Lays out one string per section. Long sections flow onto extra pages.
    static func writeTextPDF(pages: [String], to destinationURL: URL) throws {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.paragraphSpacing = 8
        paragraph.alignment = .natural

        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraph
        ]

        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let contentRect = pageBounds.insetBy(dx: 54, dy: 54)
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)

        var paintedPages = 0
        let pdfData = renderer.pdfData { context in
            for raw in pages {
                let text = raw.isEmpty ? " " : raw
                let attributed = NSAttributedString(string: text, attributes: attributes)
                let framesetter = CTFramesetterCreateWithAttributedString(attributed)
                var location = 0
                var pagesForSection = 0
                while location < attributed.length && pagesForSection < 300 {
                    context.beginPage()
                    paintedPages += 1
                    pagesForSection += 1
                    let path = CGPath(rect: contentRect, transform: nil)
                    let frame = CTFramesetterCreateFrame(
                        framesetter, CFRange(location: location, length: 0), path, nil
                    )
                    let visible = CTFrameGetVisibleStringRange(frame)
                    context.cgContext.saveGState()
                    context.cgContext.translateBy(x: 0, y: pageBounds.height)
                    context.cgContext.scaleBy(x: 1, y: -1)
                    CTFrameDraw(frame, context.cgContext)
                    context.cgContext.restoreGState()
                    guard visible.length > 0 else { break }
                    location += visible.length
                }
            }
            if paintedPages == 0 { context.beginPage() }
        }

        try pdfData.write(to: destinationURL, options: .atomic)
    }

    private static func trailingNumber(in path: String) -> Int {
        let scalars = path.reversed().prefix { $0.isNumber }.reversed()
        return Int(String(scalars)) ?? 0
    }
}

// MARK: - ZIP

/// Minimal read-only ZIP reader for Office Open XML packages.
struct OfficeZIPReader {
    private let bytes: [UInt8]

    init(data: Data) { bytes = Array(data) }

    func entryNames() throws -> [String] {
        let entries = try directoryEntries()
        return entries.map(\.name)
    }

    func data(forEntryNamed entryName: String) throws -> Data {
        let entries = try directoryEntries()
        guard let entry = entries.first(where: { $0.name == entryName }) else {
            throw OfficeConversionError.failed("文件里缺少需要的内容（\(entryName)），可能不是有效的 Office 文档。")
        }
        return try read(entry)
    }

    private struct Entry {
        var name: String
        var flags: UInt16
        var method: UInt16
        var compressedSize: Int
        var uncompressedSize: Int
        var localHeaderOffset: Int
    }

    private func directoryEntries() throws -> [Entry] {
        guard let end = endOfCentralDirectoryOffset() else {
            throw OfficeConversionError.failed("文件不是可读取的 ZIP/Office 包。")
        }
        let count = Int(readUInt16(at: end + 10))
        let directorySize = Int(readUInt32(at: end + 12))
        let directoryOffset = Int(readUInt32(at: end + 16))
        guard directoryOffset > 0, directoryOffset + directorySize <= bytes.count else {
            throw OfficeConversionError.failed("文件的目录结构损坏，无法读取。")
        }

        var entries: [Entry] = []
        var cursor = directoryOffset
        let directoryEnd = directoryOffset + directorySize
        while cursor + 46 <= directoryEnd, readUInt32(at: cursor) == 0x02014B50, entries.count < 20_000 {
            let flags = readUInt16(at: cursor + 8)
            let method = readUInt16(at: cursor + 10)
            let compressedSize = Int(readUInt32(at: cursor + 20))
            let uncompressedSize = Int(readUInt32(at: cursor + 24))
            let nameLength = Int(readUInt16(at: cursor + 28))
            let extraLength = Int(readUInt16(at: cursor + 30))
            let commentLength = Int(readUInt16(at: cursor + 32))
            let localHeaderOffset = Int(readUInt32(at: cursor + 42))
            let nameStart = cursor + 46
            let next = nameStart + nameLength + extraLength + commentLength
            guard next <= directoryEnd, nameStart + nameLength <= bytes.count,
                  let name = String(bytes: bytes[nameStart..<(nameStart + nameLength)], encoding: .utf8) else { break }
            entries.append(Entry(name: name, flags: flags, method: method,
                                 compressedSize: compressedSize, uncompressedSize: uncompressedSize,
                                 localHeaderOffset: localHeaderOffset))
            cursor = next
        }
        return entries
    }

    private func read(_ entry: Entry) throws -> Data {
        guard entry.flags & 0x0001 == 0 else {
            throw OfficeConversionError.failed("文件带有密码保护，无法读取。")
        }
        guard entry.uncompressedSize >= 0, entry.uncompressedSize <= 128 * 1024 * 1024,
              entry.localHeaderOffset + 30 <= bytes.count,
              readUInt32(at: entry.localHeaderOffset) == 0x04034B50 else {
            throw OfficeConversionError.failed("文件内容损坏，无法读取。")
        }
        let localNameLength = Int(readUInt16(at: entry.localHeaderOffset + 26))
        let localExtraLength = Int(readUInt16(at: entry.localHeaderOffset + 28))
        let bodyStart = entry.localHeaderOffset + 30 + localNameLength + localExtraLength
        let bodyEnd = bodyStart + entry.compressedSize
        guard bodyStart >= 0, bodyEnd <= bytes.count else {
            throw OfficeConversionError.failed("文件内容不完整，无法读取。")
        }
        let compressed = Data(bytes[bodyStart..<bodyEnd])
        switch entry.method {
        case 0:
            return compressed
        case 8:
            return try Self.inflateRawDeflate(compressed, expectedSize: entry.uncompressedSize, cap: 128 * 1024 * 1024)
        default:
            throw OfficeConversionError.failed("文件使用了不支持的压缩方式。")
        }
    }

    private func endOfCentralDirectoryOffset() -> Int? {
        guard bytes.count >= 22 else { return nil }
        let minimumOffset = max(0, bytes.count - 65_557)
        var offset = bytes.count - 22
        while offset >= minimumOffset {
            if readUInt32(at: offset) == 0x06054B50 { return offset }
            offset -= 1
        }
        return nil
    }

    private func readUInt16(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 1 < bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private func readUInt32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 3 < bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func inflateRawDeflate(_ data: Data, expectedSize: Int, cap: Int) throws -> Data {
        let target = min(max(expectedSize, 1), cap)
        var stream = z_stream()
        let initResult = inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initResult == Z_OK else { throw OfficeConversionError.failed("文件解压失败。") }
        defer { inflateEnd(&stream) }

        var input = [UInt8](data)
        var output = [UInt8](repeating: 0, count: target)
        let result = input.withUnsafeMutableBufferPointer { inputBuffer in
            output.withUnsafeMutableBufferPointer { outputBuffer in
                stream.next_in = inputBuffer.baseAddress
                stream.avail_in = uInt(inputBuffer.count)
                stream.next_out = outputBuffer.baseAddress
                stream.avail_out = uInt(outputBuffer.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard result == Z_STREAM_END else { throw OfficeConversionError.failed("文件解压失败，内容可能已损坏。") }
        return Data(output.prefix(min(Int(stream.total_out), target)))
    }
}

// MARK: - XML text parsers

final class OfficeWordTextParser: NSObject, XMLParserDelegate {
    private var output = ""
    private var capturesText = false

    static func parse(xml: Data) throws -> String {
        let parser = XMLParser(data: xml)
        let delegate = OfficeWordTextParser()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse() else { throw OfficeConversionError.failed("文档正文不是有效的 XML。") }
        return delegate.output
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "w:t": capturesText = true
        case "w:tab": output.append("\t")
        case "w:br", "w:cr": output.append("\n")
        case "w:tc":
            if !output.isEmpty, !output.hasSuffix("\t"), !output.hasSuffix("\n") { output.append("\t") }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturesText { output.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        switch elementName {
        case "w:t": capturesText = false
        case "w:p", "w:tr":
            if !output.hasSuffix("\n") { output.append("\n") }
        default: break
        }
    }
}

final class SharedStringParser: NSObject, XMLParserDelegate {
    private var items: [String] = []
    private var current = ""
    private var capturesText = false

    static func parse(xml: Data) throws -> [String] {
        let parser = XMLParser(data: xml)
        let delegate = SharedStringParser()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        _ = parser.parse()
        return delegate.items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "si" { current = "" }
        if elementName == "t" { capturesText = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturesText { current.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        if elementName == "t" { capturesText = false }
        if elementName == "si" { items.append(current) }
    }
}

final class SpreadsheetParser: NSObject, XMLParserDelegate {
    private var rows: [[String]] = []
    private var currentRow: [String] = []
    private var currentCell = ""
    private var cellType = ""
    private var capturesValue = false

    static func parse(xml: Data, sharedStrings: [String]) throws -> [[String]] {
        let parser = XMLParser(data: xml)
        let delegate = SpreadsheetParser()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse() else { throw OfficeConversionError.failed("工作表内容不是有效的 XML。") }
        return delegate.rows.map { row in
            row.map { value in
                if value.hasPrefix("\u{1}") {
                    let index = Int(value.dropFirst()) ?? -1
                    return sharedStrings.indices.contains(index) ? sharedStrings[index] : ""
                }
                return value
            }
        }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "row": currentRow = []
        case "c":
            currentCell = ""
            cellType = attributeDict["t"] ?? ""
        case "v", "t": capturesValue = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturesValue { currentCell.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        switch elementName {
        case "v", "t": capturesValue = false
        case "c":
            if cellType == "s" { currentRow.append("\u{1}" + currentCell) }
            else if cellType == "b" { currentRow.append(currentCell == "1" ? "TRUE" : "FALSE") }
            else { currentRow.append(currentCell) }
        case "row":
            rows.append(currentRow)
        default: break
        }
    }
}

final class SlideTextParser: NSObject, XMLParserDelegate {
    private var output = ""
    private var capturesText = false

    static func parse(xml: Data) throws -> String {
        let parser = XMLParser(data: xml)
        let delegate = SlideTextParser()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse() else { throw OfficeConversionError.failed("幻灯片内容不是有效的 XML。") }
        return delegate.output
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "a:t" { capturesText = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturesText { output.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        if elementName == "a:t" { capturesText = false }
        if elementName == "a:p", !output.hasSuffix("\n") { output.append("\n") }
    }
}

extension DOCXPreviewPDFSession {
    /// Loads the bundled docx-preview engine and renders a DOCX into paginated PDF data.
    @MainActor
    func renderWithBundledScripts(docxData: Data) async throws -> Data {
        guard let docxURL = Bundle.main.url(forResource: "docx-preview.min", withExtension: "js"),
              let jszipURL = Bundle.main.url(forResource: "jszip.min", withExtension: "js") else {
            throw OfficeConversionError.failed("离线 Word 渲染引擎没有打包进应用。")
        }
        let docxScript = try String(contentsOf: docxURL, encoding: .utf8)
        let jszipScript = try String(contentsOf: jszipURL, encoding: .utf8)
        let working = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkFlow-DOCX-\(UUID().uuidString)", isDirectory: true)
        return try await render(
            docxData: docxData,
            docxScript: docxScript,
            jszipScript: jszipScript,
            workingDirectoryURL: working
        )
    }
}
