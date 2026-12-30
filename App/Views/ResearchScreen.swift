import SwiftUI
import Foundation

struct ResearchScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var priority = false
    var body: some View {
        Page(store, "Pesquisas") {
            TextField("Qual assunto deseja pesquisar?", text: $store.researchTopic, axis: .vertical).lineLimit(2...5).formField()
            CountLine("Duração", value: $store.researchDuration, range: 1...60, unit: " min")
            Toggle("Alta prioridade", isOn: $priority).formField()
            Hint("Até duas pesquisas no iPhone, em primeiro plano. Ao sair, as consultas pausam e o prazo continua. A busca usa Wikipédia e Crossref. A triagem é local.")
            #if !os(iOS)
            Hint("Prévia sem rede externa. Abaixo você pode revisar o plano de consultas.", color: Palette.warning)
            #endif
            if let study = try? ResearchJob.plan(store.researchTopic, minutes: store.researchDuration) {
                Hint("\(study.cycles) ciclo(s) · \(study.steps.count) consultas previstas", color: Palette.cyan)
                ForEach(study.steps.filter { $0.cycle == 0 }) { step in
                    Hint(step.role.rawValue + " · " + step.phrase)
                }
            }
            ActionButton("Revisar pesquisa", "magnifyingglass") {
                store.requestStudy(store.researchTopic, minutes: store.researchDuration, priority: priority)
            }.disabled(store.researchTopic.trimmed.isEmpty)
            Eyebrow("Trabalhos")
            if store.db.hub.jobs.isEmpty { Hint("Nenhuma pesquisa iniciada.") }
            ForEach(store.db.hub.jobs) { job in
                MenuLine("doc", job.subject, job.phase.rawValue + " · \(job.completed)/\(job.steps.count) consultas") { store.show(.study(job.id)) }
            }
            MenuLine("play.fill", "Rotinas e outras execuções", "Etapas em andamento, pausas e aprovações") { store.show(.routines) }
        }
    }
}

struct ResearchDetails: View {
    @ObservedObject var store: AssistantStore
    let id: UUID
    var body: some View {
        Page(store, "Pesquisa") {
            if let job = store.job(id) {
                Text(job.subject).font(.title3.bold())
                Hint(job.phase.rawValue + " · iPhone em primeiro plano · " + (job.priority ? "Alta prioridade" : "Normal"), color: Palette.cyan)
                Hint("Início · " + LocalDate.label(job.started) + "\nPrazo · " + LocalDate.label(job.deadline))
                if let issue = job.lastIssue { Hint(issue, color: Palette.warning) }
                ProgressView(value: Double(job.completed) / Double(max(1, job.steps.count)))
                Hint("\(job.completed) de \(job.steps.count) consultas encerradas · \(job.findings.count) referências")
                if job.phase == .running {
                    Hint(job.currentCycle == nil ? "Coleta encerrada. A síntese ficará disponível no prazo definido." :
                         "Próximo ciclo · " + LocalDate.label(job.nextDate))
                    ActionButton("Pausar pesquisa", "pause.fill", primary: false) { store.stopStudy(id, cancel: false) }
                } else if !job.phase.terminal {
                    if Date() < job.deadline {
                        ActionButton("Retomar pesquisa", "play.fill") { store.resumeStudy(id) }
                    } else { Hint("O prazo expirou. As fontes já obtidas continuam disponíveis.", color: Palette.warning) }
                }
                if !job.phase.terminal {
                    ActionButton("Cancelar pesquisa", "xmark", dangerous: true) {
                        store.ask("Cancelar pesquisa?", "As referências obtidas serão preservadas.", action: "Cancelar pesquisa", destructive: true) {
                            store.stopStudy(id, cancel: true)
                        }
                    }
                }
                if !job.findings.isEmpty {
                    Eyebrow(job.phase == .finished ? "Relatório" : "Resultados parciais")
                    Text(job.report.isEmpty ? job.synthesize() : job.report).font(.subheadline)
                    if store.cloudEnabled {
                        ActionButton("Revisar síntese com Gemini", "sparkles", primary: false) {
                            let document = job.findings.enumerated().map { i, hit in
                                "[\(i+1)] " + hit.source.title + "\n" + hit.excerpt
                            }.joined(separator: "\n")
                            let query = AIQuery(text: "Compare os trechos sobre " + job.subject + ". Cite os números entre colchetes. Separe evidência, inferência e lacunas. Não use títulos como prova.", preferences: store.preferences, document: document)
                            store.requestRemote(query, target: store.thread)
                        }
                    }
                    Eyebrow("Referências")
                    ForEach(Array(job.findings.enumerated()), id: \.offset) { n, result in
                        VStack(alignment: .leading, spacing: 7) {
                            if let url = result.source.safeURL { Link("[\(n+1)] " + result.source.title, destination: url).font(.headline) }
                            Hint(result.excerpt)
                            Hint(result.role.rawValue + " · " + DayText.label(result.accessed))
                        }.padding(14).panel()
                    }
                    if let license = URL(string: "https://creativecommons.org/licenses/by-sa/4.0/") {
                        Link("Trechos da Wikipédia · colaboradores · CC BY-SA 4.0", destination: license).font(.caption)
                    }
                }
                Eyebrow("Histórico")
                ForEach(Array(job.history.indices), id: \.self) { index in Hint(job.history[index]) }
                if job.phase != .running {
                    ActionButton("Excluir pesquisa", "trash", dangerous: true) {
                        store.ask("Apagar pesquisa?", "Apaga o histórico, as fontes e o relatório deste trabalho.", action: "Excluir", destructive: true) {
                            if store.update({ $0.hub.jobs.removeAll { $0.id == id } }) { store.back() }
                        }
                    }
                }
            }
        }
    }
}
