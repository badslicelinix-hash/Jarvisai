#if !JARVIS_NO_SPOTIFY
import Foundation

/// Superfície manual. Não é uma ferramenta disponível ao Gemini, ao roteador ou a App Intents.
enum SpotifyContract {
    static let scheme = "jarvis-personal-spotify"
    static let callback = scheme + "://callback"
    static let read = "user-read-playback-state"
    static let change = "user-modify-playback-state"
    enum Category: String, CaseIterable {
        case track, artist, album, playlist
        var title: String {
            switch self {
            case .track: return "Músicas"
            case .artist: return "Artistas"
            case .album: return "Álbuns"
            case .playlist: return "Playlists"
            }
        }
    }

    static func login(clientID: String, nonce: String, challenge: String, controls: Bool) throws -> URL {
        guard clientID.count == 32, clientID.allSatisfy(\.isHexDigit), nonce.count >= 32,
              challenge.count == 43 else { throw AssistantError.invalidValue }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "accounts.spotify.com"
        components.path = "/authorize"
        var params = [URLQueryItem(name: "response_type", value: "code"),
                      URLQueryItem(name: "client_id", value: clientID), URLQueryItem(name: "redirect_uri", value: callback),
                      URLQueryItem(name: "code_challenge_method", value: "S256"), URLQueryItem(name: "code_challenge", value: challenge),
                      URLQueryItem(name: "state", value: nonce), URLQueryItem(name: "show_dialog", value: "true")]
        if controls { params.append(URLQueryItem(name: "scope", value: read + " " + change)) }
        components.queryItems = params
        guard let url = components.url else { throw AssistantError.invalidState }
        return url
    }

    static func exchangeCode(_ url: URL, nonce: String) throws -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == scheme, components.host == "callback", components.path.isEmpty,
              components.user == nil, components.password == nil, components.port == nil, components.fragment == nil,
              let params = components.queryItems, !params.contains(where: { $0.name == "error" }),
              params.filter({ $0.name == "state" }).count == 1, params.first(where: { $0.name == "state" })?.value == nonce,
              params.filter({ $0.name == "code" }).count == 1, let code = params.first(where: { $0.name == "code" })?.value,
              !code.isEmpty, code.count < 4096 else { throw AssistantError.unauthorized }
        return code
    }

    static func form(_ values: [String: String]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let result = values.keys.sorted().map { key in
            key + "=" + (values[key]?.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
        return Data(result.utf8)
    }

    struct Hit: Identifiable, Equatable {
        var title: String
        var url: URL
        var id: String { url.absoluteString }
    }

    static func results(_ data: Data, category: Category) throws -> [Hit] {
        struct Bucket: Decodable {
            struct Item: Decodable {
                var name: String?
                var external_urls: [String: String]?
            }
            var items: [Item?]?
        }
        guard let object = try? JSONDecoder().decode([String: Bucket].self, from: data),
              let pages = object[category.rawValue + "s"]?.items else { throw AssistantError.malformed }
        var seen = Set<String>()
        return pages.compactMap { item in
            guard let title = item?.name, let path = item?.external_urls?["spotify"],
                  let u = URLComponents(string: path), u.scheme == "https", u.host == "open.spotify.com",
                  u.user == nil && u.password == nil && u.port == nil,
                  u.path.hasPrefix("/" + category.rawValue + "/"), let url = u.url,
                  seen.insert(path).inserted else { return nil }
            return Hit(title: title.limited(180), url: url)
        }
    }
}
#endif
