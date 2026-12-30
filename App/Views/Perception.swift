import SwiftUI
import Foundation
#if os(iOS)
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers
import UIKit
#endif

struct AttachmentScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var text = ""
    @State private var name = "Texto colado"
    @State private var question = ""
    @State private var summary: DocumentReview?
    @State private var sendImage = false
    @State private var editorID = UUID()
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    @State private var files = false
    @State private var camera = false
    #endif

    var body: some View {
        Page(store, "Analisar arquivo") {
            if !store.isEnabled(.ocr) {
                Hint(AssistantError.disabled.message)
                MenuLine("lock", "Revisar ferramentas") { store.show(.abilities) }
            } else {
                Eyebrow("Leitura local")
                Hint("Escolha uma captura de tela, documento ou imagem. Nada é enviado ao Google durante a leitura local.")
                #if os(iOS)
                importControls
                #else
                Hint("Na prévia, cole um texto. A câmera, a fototeca e a abertura de arquivos exigem o app nativo.")
                #endif
                Eyebrow(name)
                TextField("Cole ou revise o texto aqui", text: $text, axis: .vertical)
                    .lineLimit(5...14).id(editorID).formField()
                    .onChange(of: text) { _, _ in summary = nil }
                if !text.trimmed.isEmpty {
                    ActionButton("Examinar texto localmente", "doc") {
                        guard text.count <= 28_000 else { store.notify(AssistantError.tooLong(28_000).message, warning: true); return }
                        summary = DocumentReview.extract(text)
                    }
                    if let summary { ReviewCard(report: summary) }
                    ActionButton("Salvar trecho como nota", "bookmark", primary: false) {
                        store.noteDraft = Memory(kind: .knowledge, label: name, text: text.limited(16_000))
                        store.show(.note(nil))
                    }
                    if text.count > 16_000 { Hint("A nota incluirá os primeiros 16 mil caracteres. Você pode editar antes de confirmar.") }
                }
                #if os(iOS)
                if !text.isEmpty || store.inspected?.jpeg != nil { remoteControls }
                #endif
                if !text.isEmpty || hasImage {
                    ActionButton("Descartar conteúdo", "trash", dangerous: true) {
                        store.ask("Descartar conteúdo?", "O trecho atual e a cópia temporária da imagem serão removidos.", action: "Descartar", destructive: true) {
                            clear()
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .onAppear { display(store.inspected) }
        .onChange(of: store.inspected?.id) { _, _ in display(store.inspected) }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            let session = store.fileGeneration
            Task { @MainActor in
                do {
                    let data = try await item.loadTransferable(type: Data.self)
                    guard session == store.fileGeneration, let data else { return }
                    store.inspect { try DocumentReader.image(data, name: "Foto selecionada") }
                    photo = nil
                } catch { store.notify("Não consegui ler a foto selecionada.", warning: true) }
            }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.pdf, .image, .plainText, UTType(filenameExtension: "md") ?? .plainText]) { selection in
            switch selection {
            case .success(let url): store.inspect { try DocumentReader.extract(url) }
            case .failure: store.notify("O arquivo não foi aberto.", warning: true)
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraPicker { data in
                camera = false
                if let data { store.inspect { try DocumentReader.image(data, name: "Foto da câmera") } }
            }.ignoresSafeArea()
        }
        #endif
    }

    private var hasImage: Bool {
        #if os(iOS)
        return store.inspected?.jpeg != nil
        #else
        return false
        #endif
    }

    private func clear() {
        text = ""
        name = "Texto colado"
        question = ""
        summary = nil
        sendImage = false
        editorID = UUID()
        #if os(iOS)
        photo = nil
        store.discardFile()
        #endif
    }

    #if os(iOS)
    private func display(_ item: SharedContent?) {
        guard let item else { return }
        text = item.text
        name = item.name
        sendImage = false
        summary = nil
        editorID = item.id
    }

    @ViewBuilder private var importControls: some View {
        if store.inspecting {
            HStack { ProgressView(); Text("Lendo no iPhone…").font(.subheadline) }
            ActionButton("Interromper leitura", primary: false) { clear() }
        } else {
            HStack(spacing: 8) {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Fotos", systemImage: "photo").font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 48)
                        .panel(radius: 14)
                }
                ActionButton("Arquivos", "folder", primary: false) { files = true }
                SymbolButton("camera", "Câmera", tint: Palette.cyan) {
                    guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                        store.notify("A câmera está indisponível neste dispositivo.", warning: true); return
                    }
                    Task { @MainActor in
                        if await AVCaptureDevice.requestAccess(for: .video) { camera = true }
                        else { store.notify(AssistantError.devicePermission.message, warning: true) }
                    }
                }
            }
            Hint("Até 15 MB. Em PDFs, até 20 páginas e 28 mil caracteres. Use o seletor de fotos para uma captura voluntária da tela.")
        }
        if let data = store.inspected?.jpeg, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 240)
                .clipShape(RoundedRectangle(cornerRadius: 15)).accessibilityLabel("Imagem selecionada")
        }
        if let note = store.inspected?.limitation { Hint(note, color: Palette.warning) }
    }

    @ViewBuilder private var remoteControls: some View {
        if !store.privateMode {
            Eyebrow("Análise opcional")
            if store.cloudEnabled {
                if hasImage {
                    Toggle("Enviar imagem em vez do texto", isOn: $sendImage).formField()
                    Hint("O texto editado não altera os pixels da imagem. Confira a foto antes de autorizar.")
                }
                TextField("O que você quer saber?", text: $question, axis: .vertical).lineLimit(2...5).formField()
                ActionButton("Revisar envio ao Gemini", "arrow.up", primary: false) {
                    guard sendImage && hasImage || !text.trimmed.isEmpty else {
                        store.notify("Selecione a imagem ou forneça um trecho de texto.", warning: true); return
                    }
                    let prompt = question.trimmed.isEmpty ?
                        "Resuma este conteúdo em português. Diferencie o que aparece do que é incerto." : question
                    let image = sendImage ? store.inspected?.jpeg : nil
                    let query = AIQuery(text: prompt, preferences: store.preferences, image: image, document: image == nil ? text : nil)
                    store.requestRemote(query, target: store.thread)
                }
            } else {
                MenuLine("link", "Configurar Gemini", "Para resumir, traduzir ou fazer perguntas") { store.show(.setup) }
            }
        }
    }
    #endif
}

struct ReviewCard: View {
    let report: DocumentReview
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Leitura local · \(report.words) palavras").font(.headline)
            Hint("Trecho inicial e frases que contêm expressões de decisão ou tarefa. Confira o contexto antes de usar.")
            Text(report.preview).font(.subheadline)
            if !report.decisions.isEmpty {
                Eyebrow("Possíveis decisões")
                Text(report.decisions.joined(separator: "\n")).font(.subheadline)
            }
            if !report.actions.isEmpty {
                Eyebrow("Possíveis tarefas")
                Text(report.actions.joined(separator: "\n")).font(.subheadline)
            }
        }.padding(16).panel()
    }
}

struct MeetingScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var pasted = ""
    @State private var report: DocumentReview?
    private var transcript: Binding<String> {
        #if os(iOS)
        return $store.meetingText
        #else
        return $pasted
        #endif
    }

    var body: some View {
        Page(store, "Reunião") {
            Hint("Só inicie a transcrição com autorização dos participantes. O reconhecimento usa o iPhone e não salva o áudio em arquivo.")
            #if os(iOS)
            if store.meetingMode && store.voice.active {
                if !store.voice.caption.isEmpty { Hint(store.voice.caption, color: Palette.cyan) }
                ActionButton("Finalizar trecho", "checkmark", primary: false) { store.finishVoiceTurn() }
                ActionButton("Parar transcrição", "stop.fill", dangerous: true) {
                    if store.voice.phase == .userPaused || store.voice.phase == .listening { store.finishVoiceTurn() }
                    store.stopVoice()
                }
            } else {
                ActionButton("Iniciar transcrição", "mic") {
                    guard !store.voice.active else { store.notify("Encerre a sessão de voz atual."); return }
                    store.ask("Todos autorizaram?", "Confirme que as pessoas presentes consentiram com a transcrição no aparelho. Você poderá revisar antes de salvar.",
                              action: "Confirmo e autorizo") { store.activateVoice(.meeting) }
                }
            }
            #else
            Hint("Na prévia, cole uma transcrição para revisar.")
            #endif
            Eyebrow("Texto para revisão")
            TextField("Transcrição da reunião", text: transcript, axis: .vertical).lineLimit(6...16).formField()
                .onChange(of: transcript.wrappedValue) { _, _ in report = nil }
            if !transcript.wrappedValue.trimmed.isEmpty {
                ActionButton("Identificar decisões e tarefas", "doc") {
                    report = DocumentReview.extract(transcript.wrappedValue.limited(28_000))
                }
                if let report {
                    ReviewCard(report: report)
                    ForEach(report.actions, id: \.self) { action in
                        MenuLine("plus", "Revisar tarefa", action) {
                            store.startPlan("Tarefa de reunião", operations: [.createTask(title: action.limited(300), due: nil, project: nil)],
                                            reviewFirst: true)
                        }
                    }
                }
                ActionButton("Revisar nota", "bookmark", primary: false) {
                    store.noteDraft = Memory(kind: .knowledge, label: "Reunião · " + LocalDate.label(Date()),
                                             text: transcript.wrappedValue.limited(16_000))
                    store.show(.note(nil))
                }
                if transcript.wrappedValue.count > 16_000 { Hint("A nota inclui até 16 mil caracteres.") }
                #if os(iOS)
                if store.cloudEnabled && !store.voice.active {
                    ActionButton("Revisar resumo com Gemini", primary: false) {
                        let query = AIQuery(text: "Resuma a reunião. Liste decisões, pendências e responsáveis somente quando constarem explicitamente do texto.",
                                            preferences: store.preferences, document: transcript.wrappedValue)
                        store.requestRemote(query, target: store.thread)
                    }
                }
                #endif
                ActionButton("Descartar transcrição", "trash", dangerous: true) {
                    store.ask("Descartar transcrição?", "A cópia temporária será removida.", action: "Descartar", destructive: true) {
                        store.stopVoice()
                        transcript.wrappedValue = ""
                        report = nil
                    }
                }
            }
        }
    }
}
