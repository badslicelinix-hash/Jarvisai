import SwiftUI
import Foundation
#if os(iOS)
import UniformTypeIdentifiers
#endif

struct MoneyScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var date = Date()
    @State private var showEntry = false
    @State private var creatingGoal = false
    @State private var title = ""
    @State private var amount = ""
    @State private var category = ExpenseType.other
    @State private var income = false
    @State private var when = Date()
    @State private var goal = ""
    @State private var target = ""
    @State private var saved = ""
    var body: some View {
        Page(store, "Financeiro") {
            let ledger = store.db.hub.ledger
            let rows = ledger.period(date)
            let totals = Ledger.totals(rows)
            HStack {
                SymbolButton("chevron.left", "Mês anterior") { shift(-1) }
                Spacer()
                Text(LocalDate.day(date).split(separator: " ").last.map(String.init)?.uppercased() ?? "")
                Text(String(Calendar.current.component(.year, from: date))).font(.headline)
                Spacer()
                SymbolButton("chevron.right", "Mês seguinte") { shift(1) }
            }
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Resultado dos lançamentos")
                Text(Money.brl(totals.income - totals.expenses)).font(.title.bold()).foregroundStyle(Palette.bright)
                bar("Entradas", totals.income, totals.income + totals.expenses, Palette.mint)
                bar("Saídas", totals.expenses, totals.income + totals.expenses, Palette.warning)
                if let earlier = Calendar.current.date(byAdding: .month, value: -1, to: date) {
                    let last = ledger.period(earlier)
                    if !last.isEmpty { Hint("Variação das saídas · " + Money.brl(totals.expenses - Ledger.totals(last).expenses)) }
                }
                Hint("Dados locais. Este resultado não é o saldo do banco.")
            }.padding(16).panel()
            HStack {
                ActionButton(showEntry ? "Fechar" : "Lançamento", "plus") { showEntry.toggle() }
                ActionButton("Importar CSV", "doc", primary: false) { store.show(.statement) }
            }
            if showEntry { entry }
            MenuLine("cart", "Simular compra", "Preço, compromissos e margem disponível") { store.show(.simulation) }
            goals(ledger)
            if !rows.isEmpty {
                Eyebrow("Relatório do mês")
                Hint(ledger.report(at: date))
                let patterns = ledger.recurring()
                if !patterns.isEmpty { Hint("Descrições repetidas em mais de um mês · " + patterns.prefix(5).joined(separator: ", ")) }
                Eyebrow("Lançamentos")
                ForEach(rows) { row in movement(row) }
            }
            if !ledger.items.isEmpty || !ledger.goals.isEmpty {
                ActionButton("Apagar dados financeiros", "trash", dangerous: true) {
                    store.ask("Apagar lançamentos e metas?", "Excluirá todos os meses. A ação é definitiva e não afeta o banco.", action: "Apagar", destructive: true) {
                        store.update { $0.hub.ledger = Ledger() }
                    }
                }
            }
        }
    }
    private func shift(_ n: Int) { date = Calendar.current.date(byAdding: .month, value: n, to: date) ?? date }
    private func bar(_ name: String, _ value: Int64, _ total: Int64, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            HStack { Text(name); Spacer(); Text(Money.brl(value)).foregroundStyle(tint) }.font(.subheadline)
            ProgressView(value: Double(value) / Double(max(total, 1))).tint(tint)
        }
    }
    private var entry: some View {
        VStack(spacing: 10) {
            Picker("Tipo", selection: $income) {
                Text("Saída").tag(false); Text("Entrada").tag(true)
            }.pickerStyle(.segmented)
            TextField("Descrição", text: $title).formField()
            TextField("Valor em reais", text: $amount).formField()
            DatePicker("Data", selection: $when, displayedComponents: .date).formField()
            categoryMenu($category)
            ActionButton("Salvar lançamento", "checkmark") {
                if store.update({ db in
                    let value = try Money.parse(amount)
                    guard value > 0 else { throw AssistantError.invalidValue }
                    let item = Movement(date: when, title: try ContentGuard.clean(title, limit: 180),
                                        cents: income ? value : -value, category: income ? .income : category)
                    _ = try db.hub.ledger.add([item])
                    db.record(Trace(tool: .finance, result: .ok, approved: true))
                }) { date = when; showEntry = false; amount = ""; title = "" }
            }
        }
    }
    private func categoryMenu(_ choice: Binding<ExpenseType>) -> some View {
        Picker("Categoria", selection: choice) {
            ForEach(ExpenseType.allCases, id: \.self) { c in Text(c.rawValue).tag(c) }
        }.pickerStyle(.menu).formField()
    }
    private func movement(_ row: Movement) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title).font(.headline)
                    Text(DayText.label(row.date) + " · " + Money.brl(row.cents)).font(.subheadline)
                }
                Spacer()
                SymbolButton("trash", "Excluir lançamento", tint: Palette.red, filled: false) {
                    store.ask("Excluir lançamento?", row.title, action: "Excluir", destructive: true) {
                        store.update { $0.hub.ledger.items.removeAll { $0.id == row.id } }
                    }
                }
            }
            categoryMenu(Binding(get: { row.category }, set: { new in
                store.update { db in
                    guard let i = db.hub.ledger.items.firstIndex(where: { $0.id == row.id }) else { throw AssistantError.stale }
                    db.hub.ledger.items[i].category = new
                }
            }))
        }.padding(12).panel()
    }
    @ViewBuilder private func goals(_ ledger: Ledger) -> some View {
        Button(creatingGoal ? "Fechar meta" : "Criar meta de economia") { creatingGoal.toggle() }.font(.subheadline)
        if creatingGoal {
            TextField("Meta", text: $goal).formField()
            TextField("Total desejado", text: $target).formField()
            TextField("Quanto já guardou?", text: $saved).formField()
            ActionButton("Salvar meta", "checkmark") {
                if store.update({ db in
                    let amount = try Money.parse(target)
                    let current = try Money.parse(saved)
                    guard amount > 0, current >= 0 else { throw AssistantError.invalidValue }
                    let name = try ContentGuard.clean(goal, limit: 120)
                    if let index = db.hub.ledger.goals.firstIndex(where: { $0.title.normalizedPT == name.normalizedPT }) {
                        db.hub.ledger.goals[index].target = amount
                        db.hub.ledger.goals[index].saved = current
                    } else { db.hub.ledger.goals.append(SavingsGoal(title: name, target: amount, saved: current)) }
                }) { creatingGoal = false; goal = ""; target = ""; saved = "" }
            }
        }
        ForEach(ledger.goals) { item in
            Button {
                goal = item.title
                target = String(format: "%.2f", Double(item.target)/100)
                saved = String(format: "%.2f", Double(item.saved)/100)
                creatingGoal = true
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.title).font(.headline)
                    ProgressView(value: min(1, Double(item.saved) / Double(max(1, item.target))))
                    Hint(Money.brl(item.saved) + " de " + Money.brl(item.target))
                }.padding(14).panel()
            }.buttonStyle(.plain)
        }
    }
}

struct PurchaseScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var goal = ""
    @State private var cost = ""
    @State private var available = ""
    @State private var committed = ""
    var body: some View {
        Page(store, "Simular compra") {
            Hint("A simulação fica nesta tela e não movimenta dinheiro.")
            TextField("Para que serve a compra?", text: $goal).formField()
            TextField("Preço à vista", text: $cost).formField()
            TextField("Dinheiro disponível", text: $available).formField()
            TextField("Compromissos previstos", text: $committed).formField()
            Eyebrow("Avaliação local")
            Hint(Ledger.assessment(goal: goal, cost: try? Money.parse(cost), available: try? Money.parse(available),
                                   reserved: try? Money.parse(committed), age: store.isEnabled(.profile) ? store.db.hub.profile.age : nil), color: Palette.bright)
        }
    }
}

struct StatementScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var csv = ""
    @State private var rows: [Movement] = []
    @State private var pick = false
    var body: some View {
        Page(store, "Nubank e extratos") {
            Hint("Sem conexão direta com o banco. O Open Finance exige uma instituição receptora autorizada. Use o CSV que você exportou e nunca informe senha, PIN ou número do cartão.")
            if let date = store.db.hub.ledger.lastImport { Hint("Última importação · " + LocalDate.label(date)) }
            #if os(iOS)
            ActionButton("Escolher extrato CSV", "doc") { pick = true }
            #else
            Hint("Prévia temporária. Teste somente com linhas fictícias.", color: Palette.warning)
            #endif
            TextField("Cole o CSV com cabeçalho", text: $csv, axis: .vertical).lineLimit(3...6).formField()
                .onChange(of: csv) { _, _ in rows = [] }
            Hint("Conta · Data,Valor,Identificador,Descrição\nFatura · date,title,amount\nAté 2.000 lançamentos por arquivo UTF-8. Valores positivos da fatura são despesas.")
            ActionButton("Examinar CSV", "doc", primary: false) { verify(csv) }
            if !rows.isEmpty {
                let values = Ledger.totals(rows)
                Hint("\(rows.count) linhas · entradas " + Money.brl(values.income) + " · saídas " + Money.brl(values.expenses))
                ForEach(Array(rows.prefix(12))) { row in Hint(row.title + " · " + Money.brl(row.cents)) }
                ActionButton("Importar lançamentos", "checkmark") {
                    let incoming = rows
                    store.ask("Confirmar importação?", "Serão verificadas \(incoming.count) linhas. Lançamentos aparentemente repetidos serão ignorados. Confira o resultado depois.", action: "Importar") {
                        var count = 0
                        if store.update({ db in
                            count = try db.hub.ledger.add(incoming, fromImport: true)
                            db.record(Trace(tool: .finance, result: .ok, approved: true))
                        }) {
                            store.back()
                            store.notify("\(count) lançamentos importados. \(incoming.count-count) repetidos.")
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .fileImporter(isPresented: $pick, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard url.isFileURL, let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      bytes <= 1_500_000 else { throw AssistantError.fileSize }
                let input = try String(contentsOf: url, encoding: .utf8)
                verify(input)
            } catch { store.notify("Não consegui abrir o CSV. Use um arquivo UTF-8 de até 1,5 MB.", warning: true) }
        }
        #endif
    }
    private func verify(_ value: String) {
        do { rows = try StatementReader.rows(value) }
        catch { rows = []; store.notify("Confira o cabeçalho, os valores e as datas do CSV.", warning: true) }
    }
}
