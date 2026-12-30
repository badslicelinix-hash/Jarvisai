#if os(iOS)
import Foundation
import ImageIO
import Vision
import PDFKit
import UniformTypeIdentifiers
import SwiftUI
import AVFoundation
import UIKit

enum DocumentReader {
    static let byteLimit = 15_000_000
    static let textLimit = 28_000

    static func extract(_ url: URL) throws -> SharedContent {
        guard url.isFileURL else { throw AssistantError.fileType }
        try Task.checkCancellation()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let metadata = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentTypeKey])
        guard metadata.isSymbolicLink != true else { throw AssistantError.fileType }
        guard metadata.isRegularFile == true, let bytes = metadata.fileSize, bytes > 0, bytes <= byteLimit else {
            throw AssistantError.fileSize
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try Task.checkCancellation()
        guard data.count <= byteLimit else { throw AssistantError.fileSize }
        let name = url.lastPathComponent.limited(120)
        if metadata.contentType?.conforms(to: .image) == true { return try image(data, name: name) }
        if metadata.contentType?.conforms(to: .pdf) == true { return try pdf(data, name: name) }
        if metadata.contentType?.conforms(to: .plainText) == true || ["txt", "md", "markdown"].contains(url.pathExtension.lowercased()) {
            guard let text = String(data: data, encoding: .utf8), !text.trimmed.isEmpty else { throw AssistantError.noText }
            return SharedContent(name: name, text: text.limited(textLimit), jpeg: nil,
                                 limitation: text.count > textLimit ? "Exibindo os primeiros 28 mil caracteres." : nil)
        }
        throw AssistantError.fileType
    }

    static func image(_ data: Data, name: String) throws -> SharedContent {
        try Task.checkCancellation()
        guard data.count <= byteLimit else { throw AssistantError.fileSize }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw AssistantError.fileType }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1800,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw AssistantError.fileType
        }
        // Reconstrói JPEG a partir dos pixels orientados, sem copiar EXIF, nome do arquivo ou GPS.
        let clean = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(clean, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw AssistantError.fileType
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.83] as CFDictionary)
        guard CGImageDestinationFinalize(destination), clean.length <= 4_000_000 else { throw AssistantError.fileSize }
        let text = (try? recognize(image)) ?? ""
        try Task.checkCancellation()
        let note = text.isEmpty ? "Sem texto detectado pelo OCR local. Você pode revisar a imagem antes de escolher uma análise visual." :
            (text.count > textLimit ? "Texto limitado aos primeiros 28 mil caracteres." : nil)
        return SharedContent(name: name, text: text.limited(textLimit), jpeg: clean as Data, limitation: note)
    }

    static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let languages = (try? request.supportedRecognitionLanguages()) ?? []
        let supported = ["pt-BR", "pt-PT", "en-US"].filter { languages.contains($0) }
        if !supported.isEmpty { request.recognitionLanguages = supported }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func pdf(_ data: Data, name: String) throws -> SharedContent {
        guard let document = PDFDocument(data: data), !document.isLocked, document.allowsCopying else {
            throw AssistantError.fileType
        }
        let pages = min(20, document.pageCount)
        var content = ""
        var failures = 0
        var processed = 0
        for index in 0..<pages {
            try Task.checkCancellation()
            let pageText: String = autoreleasepool {
                guard let page = document.page(at: index) else { return "" }
                if let text = page.string?.trimmed, !text.isEmpty { return text }
                let bounds = page.bounds(for: .cropBox)
                let size = max(bounds.width, bounds.height)
                guard size.isFinite, size > 0, bounds.width > 0, bounds.height > 0 else { return "" }
                let thumbnail = page.thumbnail(of: CGSize(width: 1500 * bounds.width/size, height: 1500 * bounds.height/size), for: .cropBox)
                guard let pixels = thumbnail.cgImage else { return "" }
                return (try? recognize(pixels)) ?? ""
            }
            processed += 1
            if pageText.isEmpty { failures += 1; continue }
            content += "Página \(index+1)\n" + pageText + "\n\n"
            if content.count >= textLimit { break }
        }
        guard !content.isEmpty else { throw AssistantError.noText }
        var notes = ["\(processed) de \(document.pageCount) páginas processadas."]
        if failures > 0 { notes.append("\(failures) sem texto legível.") }
        if content.count > textLimit { notes.append("Trecho limitado a 28 mil caracteres.") }
        return SharedContent(name: name, text: content.limited(textLimit), jpeg: nil, limitation: notes.joined(separator: " "))
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    let result: (Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: result) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.cameraCaptureMode = .photo
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                  didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.86))
        }
    }
}

extension AssistantStore {
    /// Um arquivo recebido pelo seletor do sistema é um dado, nunca um comando.
    func receiveDocument(_ url: URL) {
        guard url.isFileURL else { return }
        guard isEnabled(.ocr) else { notify(AssistantError.disabled.message, warning: true); return }
        guard review == nil && !voice.active && !deviceBusy && !inspecting else {
            notify("Termine a operação atual e abra o arquivo outra vez.", warning: true)
            return
        }
        ask("Ler arquivo neste iPhone?",
            url.lastPathComponent.limited(120) + "\n\nA leitura substituirá o conteúdo temporário da tela de análise. Nada será enviado ao Google.",
            action: "Ler no iPhone") { [weak self] in
            guard let self else { return }
            self.show(.attachments)
            self.inspect { try DocumentReader.extract(url) }
        }
    }

    func discardFile() {
        documentJob?.cancel()
        documentJob = nil
        fileGeneration = UUID()
        inspected = nil
        inspecting = false
    }

    func inspect(_ action: @escaping @Sendable () throws -> SharedContent) {
        guard !inspecting && isEnabled(.ocr) else { notify(AssistantError.disabled.message, warning: true); return }
        let token = UUID()
        fileGeneration = token
        inspecting = true
        inspected = nil
        let task = Task.detached(priority: .userInitiated) { try action() }
        documentJob = task
        Task { @MainActor [weak self] in
            defer {
                if self?.fileGeneration == token {
                    self?.documentJob = nil
                    self?.inspecting = false
                }
            }
            do {
                let result = try await task.value
                guard let self, self.fileGeneration == token, self.isEnabled(.ocr) else { return }
                self.inspected = result
                self.update { $0.record(Trace(tool: .ocr, result: .ok, approved: true)) }
            } catch {
                guard let self, self.fileGeneration == token else { return }
                self.notify((error as? AssistantError)?.message ?? "Não consegui abrir esse arquivo.", warning: true)
                self.update { $0.record(Trace(tool: .ocr, result: .failed, approved: true)) }
            }
        }
    }
}
#endif
