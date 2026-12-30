import Foundation

struct DocumentReview: Equatable {
    let heading: String
    let preview: String
    let words: Int
    let decisions: [String]
    let actions: [String]

    /// Triagem extrativa local. Nunca atribui um responsável nem muda o texto de uma decisão.
    static func extract(_ text: String) -> DocumentReview {
        let original = text.trimmed
        let segments = original.split(whereSeparator: { $0.isNewline || $0 == "." || $0 == "!" || $0 == "?" })
            .map { String($0).trimmed }.filter { !$0.isEmpty }
        let decisionMarkers = ["decidimos", "ficou decidido", "aprovamos", "decisao", "combinamos", "ficou definido"]
        let actionMarkers = ["precisamos", "tarefa", "proximo passo", "pendencia", "ficou de", "deve", "enviar", "preparar"]
        func extract(_ markers: [String]) -> [String] {
            var result: [String] = []
            for sentence in segments {
                let words = " " + sentence.spokenWords + " "
                if markers.contains(where: { words.contains(" " + $0 + " ") }), !result.contains(sentence) {
                    result.append(sentence.limited(350))
                }
                if result.count == 10 { break }
            }
            return result
        }
        return DocumentReview(heading: segments.first?.limited(80) ?? "",
                              preview: segments.prefix(3).joined(separator: ". ").limited(550),
                              words: original.split(whereSeparator: { $0.isWhitespace }).count,
                              decisions: extract(decisionMarkers), actions: extract(actionMarkers))
    }
}

struct SharedContent: Identifiable, Equatable {
    var id = UUID()
    let name: String
    let text: String
    let jpeg: Data?
    let limitation: String?
}
