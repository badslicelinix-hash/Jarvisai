import SwiftUI
import Foundation

struct HomeScreen: View {
    @ObservedObject var store: AssistantStore
    @Environment(\.dynamicTypeSize) private var type
    private var headline: String {
        if store.voice.preparing { return "Iniciando a voz…" }
        if store.voice.active { return store.voice.phase.title }
        if let active = store.working { return active.rawValue + "…" }
        if store.activeRunID != nil { return "Executando etapas" }
        let name = store.db.hub.profile.address
        if store.isEnabled(.profile) && !name.isEmpty { return "Olá, " + name + "!" }
        return "Como posso ajudar?"
    }
    private var detail: String {
        if store.voice.listening { return store.voice.live ? "Microfone ativo · Gemini Live" : "Microfone ativo · No aparelho" }
        if store.voice.preparing { return "Aguardando acesso ao microfone" }
        if let id = store.activeRunID, let run = store.run(id) { return run.title }
        if store.working != nil { return "Acompanhe em Conversas" }
        if store.db.hub.profile.channel == .text { return "Escreva para começar" }
        return "Toque no núcleo para falar"
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            let compact = h < 650
            let wide = w >= 550 && w > h
            let orb = min(380.0, min(w - 18, max(156.0, h * (compact ? 0.43 : 0.46))))
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    header.padding(.top, compact ? 6 : 13)
                    if wide {
                        HStack(spacing: 18) {
                            voiceButton(min(270.0, min(w * 0.30, max(130, h - 84))))
                            VStack(spacing: 0) {
                                status(compact: true)
                                Spacer(minLength: 12)
                                composer
                                reminder(compact: true)
                                quickAccess
                            }.frame(maxWidth: 440)
                        }.padding(.vertical, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Spacer(minLength: compact ? 6 : 12)
                        voiceButton(orb)
                        status(compact: compact)
                        Spacer(minLength: compact ? 15 : 25)
                        composer
                        reminder(compact: compact)
                        quickAccess
                        Spacer(minLength: compact ? 12 : 22)
                    }
                }.frame(maxWidth: wide ? 790 : 540).frame(minHeight: max(0, h - 1))
                    .padding(.horizontal, w < 360 ? 14 : 21).frame(maxWidth: .infinity)
            }
        }
    }

    private func voiceButton(_ orb: CGFloat) -> some View {
        Button { store.toggleVoice() } label: {
            Orb(phase: store.voice.phase, energy: store.voice.power,
                work: store.activeRunID != nil ? .executing : store.working, still: store.preferences.reduceMotion)
                .frame(width: orb, height: orb).contentShape(Circle())
        }.buttonStyle(.plain)
            .accessibilityLabel(store.voice.active ? "Encerrar sessão de voz" : "Iniciar sessão de voz")
            .accessibilityValue(detail)
    }

    private func status(compact: Bool) -> some View {
        VStack(spacing: 7) {
            Text(headline).font(.system(size: type.isAccessibilitySize ? 32 : compact ? 24 : 27, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center).foregroundStyle(Palette.bright)
            Text(detail).font(.system(size: 15)).foregroundStyle(store.voice.listening ? Palette.cyan : Palette.muted)
        }.padding(.top, compact ? 4 : 10)
    }

    @ViewBuilder private var composer: some View {
        if store.voice.active {
            VoiceControls(store: store)
        } else {
            ComposerBar(store: store, home: true)
        }
    }

    @ViewBuilder private func reminder(compact: Bool) -> some View {
        if let pending = store.db.runs.first(where: { !$0.status.terminal }), !store.voice.active {
            Button { store.show(.run(pending.id)) } label: {
                HStack {
                    Image(systemName: "arrow.clockwise.circle")
                    Text(pending.title).lineLimit(1)
                    Spacer()
                    Text(pending.status.label)
                }.font(.caption).foregroundStyle(Palette.cyan).padding(.horizontal, 3)
                    .frame(minHeight: 42).contentShape(Rectangle())
            }.buttonStyle(.plain)
        } else if !store.voice.active && !store.db.hub.introduced && !store.privateMode && store.isEnabled(.profile) {
            HStack {
                Button("Personalizar meu JARVIS") { store.show(.profile) }.foregroundStyle(Palette.cyan)
                Spacer()
                Button("Pular") { store.update { $0.hub.introduced = true } }.foregroundStyle(Palette.muted)
            }.font(.subheadline).frame(minHeight: 46).padding(.horizontal, 6)
        } else if !store.voice.active && store.preferences.proactive && !store.preferences.quiet(at: Date()),
                  let task = store.db.openTasks.first, (task.priority || task.overdue(Date())) {
            Button { store.show(.agenda) } label: {
                HStack {
                    Image(systemName: "clock")
                    Text(task.overdue(Date()) ? "Atrasada" : "Prioridade")
                    Text(task.title).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right")
                }.font(.caption).foregroundStyle(Palette.warning).frame(minHeight: 42)
            }.buttonStyle(.plain)
        } else { Spacer(minLength: compact ? 14 : 20) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Emblem().frame(width: 34, height: 34)
            Text("JARVIS").font(.system(size: 18, weight: .bold, design: .rounded)).tracking(3.4)
                .foregroundStyle(Palette.bright).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Button { store.show(store.privateMode ? .privacy : .integrations) } label: {
                HStack(spacing: 7) {
                    let shade = store.online == false ? Palette.warning : store.privateMode ? Palette.cyan : Palette.mint
                    Circle().fill(shade).frame(width: 6.5, height: 6.5)
                    Text(store.cloudLabel).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.bright).lineLimit(1)
                }.padding(.horizontal, 12).padding(.vertical, 8).panel(radius: 22, color: Palette.card.opacity(0.77))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Conexão: " + store.cloudLabel)
            SymbolButton("slider.horizontal.3", "Configurações") { store.show(.settings) }
        }
    }

    private var quickAccess: some View {
        HStack(spacing: 10) {
            shortcut("checkmark.circle", "Nova tarefa", .createTask(nil))
            shortcut("viewfinder", "Ler arquivo", .attachments)
            shortcut("bolt", "Rotinas", .routines)
        }
    }

    private func shortcut(_ symbol: String, _ text: String, _ destination: Screen) -> some View {
        Button { store.show(destination) } label: {
            VStack(spacing: 10) {
                QuickGlyph(symbol: symbol).frame(width: 24, height: 24)
                Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.bright)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.87)
            }.frame(maxWidth: .infinity, minHeight: 84)
                .panel(radius: 17, color: Palette.card.opacity(0.74), edge: Palette.line.opacity(0.58))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(text)
    }
}

struct QuickGlyph: View {
    let symbol: String
    var body: some View {
        Canvas { ctx, _ in
            var p = Path()
            if symbol == "viewfinder" {
                for point in [CGPoint(x: 3, y: 3), CGPoint(x: 21, y: 3), CGPoint(x: 21, y: 21), CGPoint(x: 3, y: 21)] {
                    let dx: CGFloat = point.x > 10 ? -5 : 5
                    let dy: CGFloat = point.y > 10 ? -5 : 5
                    p.move(to: CGPoint(x: point.x+dx, y: point.y))
                    p.addLine(to: point); p.addLine(to: CGPoint(x: point.x, y: point.y+dy))
                }
                p.move(to: CGPoint(x: 6, y: 10)); p.addLine(to: CGPoint(x: 18, y: 10))
                p.move(to: CGPoint(x: 6, y: 14)); p.addLine(to: CGPoint(x: 15, y: 14))
            } else if symbol == "bolt" {
                p.move(to: CGPoint(x: 14, y: 2))
                for point in [CGPoint(x: 4, y: 14), CGPoint(x: 11, y: 14), CGPoint(x: 10, y: 22),
                              CGPoint(x: 20, y: 10), CGPoint(x: 13, y: 10)] { p.addLine(to: point) }
                p.closeSubpath()
            } else {
                p.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 19, height: 19))
                p.move(to: CGPoint(x: 8, y: 12)); p.addLine(to: CGPoint(x: 11, y: 15)); p.addLine(to: CGPoint(x: 16.3, y: 9.2))
            }
            ctx.stroke(p, with: .color(Palette.cyan), style: StrokeStyle(lineWidth: 1.85, lineCap: .round, lineJoin: .round))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct VoiceControls: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        VStack(spacing: 10) {
            if !store.voice.caption.isEmpty {
                Text(store.voice.caption).lineLimit(3).font(.subheadline).foregroundStyle(Palette.bright)
                    .multilineTextAlignment(.center)
            }
            HStack {
                if store.voice.listening {
                    ActionButton("Enviar fala", "arrow.up", primary: false) { store.finishVoiceTurn() }
                }
                ActionButton("Encerrar", "stop.fill", dangerous: true) { store.stopVoice() }
            }
        }
    }
}

struct ComposerBar: View {
    @ObservedObject var store: AssistantStore
    let home: Bool

    var body: some View {
        let empty = store.composer.trimmed.isEmpty
        HStack(spacing: 4) {
            SymbolButton("plus", "Anexar arquivo", tint: Palette.muted, filled: false) { store.show(.attachments) }
            TextField("", text: $store.composer, prompt: Text(home ? "Escreva uma mensagem" : "Mensagem").foregroundColor(Palette.muted))
                .font(.system(size: 15)).foregroundStyle(Palette.bright)
                .textFieldStyle(.plain).submitLabel(.send)
                .onSubmit { if !empty { store.send(store.composer) } }
                .accessibilityLabel("Mensagem")
            Button {
                if store.working != nil { store.cancelJob() }
                else if empty { store.toggleVoice() }
                else { store.send(store.composer) }
            } label: {
                Image(systemName: store.working != nil ? "stop.fill" : empty ? "mic.fill" : "arrow.up")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.black)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Palette.cyan))
            }.buttonStyle(.plain).accessibilityLabel(store.working != nil ? "Interromper" : empty ? "Microfone" : "Enviar")
        }.padding(.leading, 2).padding(.trailing, 7).padding(.vertical, 7)
            .panel(radius: 31, color: Palette.card, edge: Palette.cyan.opacity(0.27))
    }
}
