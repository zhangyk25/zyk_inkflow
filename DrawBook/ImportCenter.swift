import Foundation
import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Where an imported file came from. Used for the "habit" statistics and for the
/// "quick import" button that learns which route the user prefers.
enum ImportOrigin: String, Codable, CaseIterable {
    case files
    case shareSheet
    case dragDrop
    case pasteboard

    var title: String {
        switch self {
        case .files: return "文件"
        case .shareSheet: return "微信 / 其他应用"
        case .dragDrop: return "拖拽"
        case .pasteboard: return "剪贴板"
        }
    }
}

/// One line of the import history shown in the import hub.
struct ImportRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var fileName: String
    var origin: ImportOrigin
    var date = Date()
    var notebookID: String?
    var succeeded: Bool
    var detail: String?
}

/// Single entry point for every document that enters the library.
///
/// It accepts PDFs, pictures, editable backups and WPS / Microsoft Office files.
/// Office files are converted to a PDF page or pages offline, then handed to
/// `NotebookStore.importPDF` so they arrive as a normal annotatable notebook.
@MainActor
final class ImportCenter: ObservableObject {
    @Published var isWorking = false
    @Published var statusText: String?
    @Published var isFileImporterPresented = false
    @Published private(set) var history: [ImportRecord] = []

    private let historyKey = "inkflow.importHistory"
    private let maximumHistory = 24

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "bmp", "tiff"]

    /// The content types offered by the document picker. `.item` lets WPS files through
    /// even when iOS has no registered type for them; unsupported files get a clear message.
    static var pickerContentTypes: [UTType] {
        var types: [UTType] = [.item]
        if let backup = UTType(filenameExtension: "papernest") { types.insert(backup, at: 0) }
        return types
    }

    init() { loadHistory() }

    // MARK: - Public API

    /// Imports one or more files. Returns the notebook opened last, if any.
    @discardableResult
    func importFiles(_ urls: [URL], origin: ImportOrigin, store: NotebookStore) async -> UUID? {
        guard !urls.isEmpty else { return nil }
        isWorking = true
        statusText = nil
        defer { isWorking = false; statusText = nil }

        var lastNotebook: UUID?
        for url in urls {
            if Task.isCancelled { break }
            let name = url.lastPathComponent
            statusText = "正在导入 \(name)…"
            if let id = await importOne(url, origin: origin, store: store) {
                lastNotebook = id
                append(ImportRecord(fileName: name, origin: origin, notebookID: id.uuidString, succeeded: true, detail: nil))
            } else {
                let detail = store.errorMessage ?? "无法导入这个文件。"
                append(ImportRecord(fileName: name, origin: origin, notebookID: nil, succeeded: false, detail: detail))
            }
        }
        return lastNotebook
    }

    /// Imports whatever image or file URL currently sits on the pasteboard.
    @discardableResult
    func importFromPasteboard(store: NotebookStore) async -> UUID? {
        if let image = UIPasteboard.general.image, let data = image.pngData() {
            if let pdfURL = try? Self.writeImageAsPDF(data: data, title: "粘贴的图片") {
                let id = store.importPDF(from: pdfURL)
                try? FileManager.default.removeItem(at: pdfURL)
                append(ImportRecord(fileName: "粘贴的图片", origin: .pasteboard, notebookID: id?.uuidString,
                                    succeeded: id != nil, detail: id == nil ? store.errorMessage : nil))
                return id
            }
        }
        if let urls = UIPasteboard.general.urls, !urls.isEmpty {
            return await importFiles(urls, origin: .pasteboard, store: store)
        }
        store.errorMessage = "剪贴板里没有可以导入的图片或文件。"
        return nil
    }

    // MARK: - Routing

    private func importOne(_ url: URL, origin: ImportOrigin, store: NotebookStore) async -> UUID? {
        let ext = url.pathExtension.lowercased()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        if ext == "pdf" {
            return store.importPDF(from: url)
        }
        if ext == "papernest" {
            return store.importBackup(from: url)
        }

        if Self.imageExtensions.contains(ext) {
            guard let data = try? Data(contentsOf: url) else {
                store.errorMessage = "无法读取这张图片。"
                return nil
            }
            let title = Self.safeTitle(url.deletingPathExtension().lastPathComponent)
            guard let pdfURL = try? Self.writeImageAsPDF(data: data, title: title) else {
                store.errorMessage = "无法识别这张图片的格式。"
                return nil
            }
            defer { try? FileManager.default.removeItem(at: pdfURL) }
            return store.importPDF(from: pdfURL)
        }

        if OfficeConversion.canConvert(url) {
            do {
                statusText = "正在转换 \(url.lastPathComponent)…"
                let pdfURL = try await Self.convertOffice(url: url)
                defer { try? FileManager.default.removeItem(at: pdfURL.deletingLastPathComponent()) }
                return store.importPDF(from: pdfURL)
            } catch {
                store.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                return nil
            }
        }

        store.errorMessage = "不支持导入 .\(ext.isEmpty ? "未知" : ext) 文件。可以导入 PDF、图片、WPS/Office 文档和可编辑备份。"
        return nil
    }

    /// Converts an Office / WPS file and renames the result so the new notebook keeps
    /// the original document title.
    private static func convertOffice(url: URL) async throws -> URL {
        let converted = try await OfficeConversion.convertToPDF(at: url)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkFlow-Convert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let title = Self.safeTitle(url.deletingPathExtension().lastPathComponent)
        let destination = folder.appendingPathComponent("\(title).pdf")
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: converted, to: destination)
        return destination
    }

    // MARK: - Image → PDF

    /// Turns a picture into a single-page PDF so it can be annotated like any other page.
    static func writeImageAsPDF(data: Data, title: String) throws -> URL {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
            throw OfficeConversionError.failed("无法识别这张图片的格式。")
        }
        // Keep pages within a comfortable A4-ish range while preserving proportions.
        let maxEdge: CGFloat = 1_400
        let scale = min(1, maxEdge / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let bounds = CGRect(origin: .zero, size: size)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let pdf = renderer.pdfData { context in
            context.beginPage()
            image.draw(in: bounds)
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkFlow-Image-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appendingPathComponent("\(title).pdf")
        try pdf.write(to: output, options: .atomic)
        return output
    }

    // MARK: - History

    private func append(_ record: ImportRecord) {
        history.insert(record, at: 0)
        if history.count > maximumHistory { history.removeLast(history.count - maximumHistory) }
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
        // One place records the habit event, so every import path (hub, file picker,
        // share sheet, pasteboard) feeds the learning engine exactly once per success.
        if record.succeeded {
            HabitEngine.shared.record(.importCompleted, value: record.origin.rawValue)
        }
    }

    /// A file-system safe, length-bounded title for generated PDFs.
    static func safeTitle(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
        guard !cleaned.isEmpty else { return "导入的文档" }
        return String(cleaned.prefix(80))
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let decoded = try? JSONDecoder().decode([ImportRecord].self, from: data) else { return }
        history = decoded
    }

    /// The most used import route, so the primary button can jump straight to it.
    var preferredOrigin: ImportOrigin {
        var counts: [ImportOrigin: Int] = [:]
        for record in history.prefix(20) { counts[record.origin, default: 0] += 1 }
        return counts.max { $0.value < $1.value }?.key ?? .files
    }
}
