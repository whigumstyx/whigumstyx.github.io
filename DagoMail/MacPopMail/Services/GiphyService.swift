import Foundation

/// Minimal Giphy REST client (search + trending) for compose GIF insert.
enum GiphyService {
    struct GIF: Identifiable, Hashable {
        let id: String
        let title: String
        let pageURL: URL?
        let previewURL: URL
        let insertURL: URL
        let width: Int
        let height: Int
    }

    enum ServiceError: LocalizedError {
        case missingAPIKey
        case badURL
        case httpStatus(Int)
        case decoding
        case empty

        var errorDescription: String? {
            switch self {
            case .missingAPIKey:
                return "Add a free Giphy API key in Settings → Appearance."
            case .badURL:
                return "Could not build the Giphy request."
            case .httpStatus(let code):
                return "Giphy returned HTTP \(code)."
            case .decoding:
                return "Could not read Giphy results."
            case .empty:
                return "No GIFs found."
            }
        }
    }

    static func apiKey() -> String? {
        let key = (try? KeychainStore.loadGiphyAPIKey())?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (key?.isEmpty == false) ? key : nil
    }

    static func trending(limit: Int = 24) async throws -> [GIF] {
        try await fetch(path: "/v1/gifs/trending", query: [
            "limit": String(limit),
            "rating": "pg"
        ])
    }

    static func search(query: String, limit: Int = 24) async throws -> [GIF] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try await trending(limit: limit) }
        return try await fetch(path: "/v1/gifs/search", query: [
            "q": trimmed,
            "limit": String(limit),
            "rating": "pg",
            "lang": "en"
        ])
    }

    /// Turns a pasted Giphy page or media link into a GIF file URL.
    static func mediaURL(fromLink raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains("://") {
            trimmed = "https://\(trimmed)"
        }
        guard let url = URL(string: trimmed), let host = url.host?.lowercased() else { return nil }
        if url.path.lowercased().hasSuffix(".gif") {
            return url
        }
        guard host == "giphy.com" || host == "www.giphy.com" || host.hasSuffix(".giphy.com") else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        if let mediaIndex = parts.firstIndex(of: "media"), parts.indices.contains(mediaIndex + 1) {
            let id = parts[mediaIndex + 1]
            guard id.count >= 4 else { return nil }
            return URL(string: "https://media.giphy.com/media/\(id)/giphy.gif")
        }
        let slug = parts.last ?? ""
        let id = slug.split(separator: "-").last.map(String.init) ?? slug
        guard id.count >= 4, id.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return URL(string: "https://media.giphy.com/media/\(id)/giphy.gif")
    }

    static func downloadData(from url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ServiceError.httpStatus(http.statusCode)
        }
        guard !data.isEmpty else { throw ServiceError.empty }
        return data
    }

    // MARK: - Private

    private static func fetch(path: String, query: [String: String]) async throws -> [GIF] {
        guard let key = apiKey() else { throw ServiceError.missingAPIKey }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.giphy.com"
        components.path = path
        var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "api_key", value: key))
        components.queryItems = items

        guard let url = components.url else { throw ServiceError.badURL }

        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ServiceError.httpStatus(http.statusCode)
        }

        guard let decoded = try? JSONDecoder().decode(APIResponse.self, from: data) else {
            throw ServiceError.decoding
        }
        let gifs = decoded.data.compactMap(GIF.init(dto:))
        guard !gifs.isEmpty else { throw ServiceError.empty }
        return gifs
    }
}

// MARK: - Decoding

private extension GiphyService {
    struct APIResponse: Decodable {
        let data: [GIFDTO]
    }

    struct GIFDTO: Decodable {
        let id: String
        let title: String?
        let url: String?
        let images: ImagesDTO?
    }

    struct ImagesDTO: Decodable {
        let fixedHeightSmall: ImageDTO?
        let fixedHeight: ImageDTO?
        let downsized: ImageDTO?
        let original: ImageDTO?

        enum CodingKeys: String, CodingKey {
            case fixedHeightSmall = "fixed_height_small"
            case fixedHeight = "fixed_height"
            case downsized
            case original
        }
    }

    struct ImageDTO: Decodable {
        let url: String?
        let width: String?
        let height: String?
    }
}

private extension GiphyService.GIF {
    init?(dto: GiphyService.GIFDTO) {
        guard let images = dto.images else { return nil }
        let insert = images.fixedHeight ?? images.downsized ?? images.original
        let preview = images.fixedHeightSmall ?? images.fixedHeight ?? insert
        guard let insertURLString = insert?.url, let insertURL = URL(string: insertURLString),
              let previewURLString = preview?.url, let previewURL = URL(string: previewURLString)
        else { return nil }

        id = dto.id
        title = (dto.title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? "GIF"
        pageURL = dto.url.flatMap(URL.init(string:))
        self.previewURL = previewURL
        self.insertURL = insertURL
        width = Int(insert?.width ?? "") ?? 200
        height = Int(insert?.height ?? "") ?? 200
    }
}
