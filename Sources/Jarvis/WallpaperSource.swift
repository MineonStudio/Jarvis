import Foundation

enum WallpaperAPIError: LocalizedError, Equatable {
    case invalidURL
    case invalidResponse
    case httpStatus(Int)
    case invalidPayload

    var errorDescription: String? {
        switch self {
        case .invalidURL: "壁纸源地址无效"
        case .invalidResponse: "壁纸源返回了无效响应"
        case let .httpStatus(status): "壁纸源请求失败（HTTP \(status)）"
        case .invalidPayload: "壁纸源数据格式无法识别"
        }
    }
}

protocol WallpaperSourceProviding: Sendable {
    func search(page: Int, filters: WallpaperSearchFilters) async throws -> WallpaperPage
}

enum WallpaperHTTP {
    static let userAgent =
        "Jarvis/\(JarvisAppVersion.shortVersion) (https://github.com/MineonStudio/Jarvis; wallpaper)"

    static func request(url: URL, timeout: TimeInterval = 12) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func data(
        for request: URLRequest,
        session: URLSession,
        expectsJSON: Bool = true
    ) async throws -> Data {
        var request = request
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data, expectsJSON: expectsJSON)
        return data
    }

    /// Wallhaven's outage page is HTML with HTTP 200. Reject anything that is
    /// not a JSON document before the decoder produces a confusing payload error.
    static func validate(
        response: URLResponse,
        data: Data,
        expectsJSON: Bool = true
    ) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw WallpaperAPIError.invalidResponse
        }
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            throw WallpaperAPIError.httpStatus(httpResponse.statusCode)
        }
        guard expectsJSON else { return }
        let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("html") {
            throw WallpaperAPIError.invalidPayload
        }
        let trimmed = data.drop(while: { [0x09, 0x0A, 0x0D, 0x20].contains($0) })
        guard let first = trimmed.first, first == 0x7B || first == 0x5B else {
            throw WallpaperAPIError.invalidPayload
        }
    }
}

final class WallhavenWallpaperSource: WallpaperSourceProviding, @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func search(page: Int, filters: WallpaperSearchFilters) async throws -> WallpaperPage {
        let apiKey = try WallhavenAPIKeyStore.shared.read()
        let url = try Self.searchURL(
            page: page,
            filters: filters,
            includesNSFW: apiKey?.isEmpty == false
        )

        var request = WallpaperHTTP.request(url: url)
        if let apiKey, !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        }
        let data = try await WallpaperHTTP.data(
            for: request,
            session: session
        )
        return try Self.decode(data: data)
    }

    static func searchURL(
        page: Int,
        filters: WallpaperSearchFilters,
        includesNSFW: Bool = false
    ) throws -> URL {
        var components = URLComponents(string: "https://wallhaven.cc/api/v1/search")
        let selectedPurities = filters.purities
            ?? (includesNSFW ? Set(WallpaperPurity.allCases) : Set([.sfw, .sketchy]))
        // Wallhaven purity bits are ordered SFW, Sketchy, NSFW.
        let purities = [WallpaperPurity.sfw, .sketchy, .nsfw]
            .map { selectedPurities.contains($0) ? "1" : "0" }
            .joined()
        components?.queryItems = [
            URLQueryItem(name: "categories", value: "111"),
            URLQueryItem(name: "purity", value: purities == "000" ? "100" : purities),
            URLQueryItem(name: "sorting", value: filters.sorting.apiValue),
            URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "page", value: "\(max(1, page))")
        ]
        if filters.sorting == .toplist {
            components?.queryItems?.append(URLQueryItem(name: "topRange", value: filters.topRange.apiValue))
        }
        let minimumResolution = filters.resolution.minimumResolution
            ?? (filters.resolution == .custom ? normalizedResolution(filters.customMinimumResolution) : nil)
        if let minimumResolution {
            components?.queryItems?.append(
                URLQueryItem(name: "atleast", value: minimumResolution)
            )
        }
        if let ratio = filters.ratio.apiValue {
            components?.queryItems?.append(URLQueryItem(name: "ratios", value: ratio))
        }
        if let color = filters.color {
            components?.queryItems?.append(URLQueryItem(name: "colors", value: color.rawValue))
        }
        let tag = filters.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tag.isEmpty {
            components?.queryItems?.append(URLQueryItem(name: "q", value: tag))
        }
        let seed = filters.randomSeed.trimmingCharacters(in: .whitespacesAndNewlines)
        if filters.sorting == .random,
           seed.count == 6,
           seed.utf8.allSatisfy({
               (48 ... 57).contains($0) || (65 ... 90).contains($0) || (97 ... 122).contains($0)
           })
        {
            components?.queryItems?.append(URLQueryItem(name: "seed", value: seed))
        }
        guard let url = components?.url else {
            throw WallpaperAPIError.invalidURL
        }
        return url
    }

    private static func normalizedResolution(_ rawValue: String?) -> String? {
        guard let rawValue else { return nil }
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = value.lowercased().split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let width = Int(parts[0]), width > 0,
              let height = Int(parts[1]), height > 0
        else {
            return nil
        }
        return "\(width)x\(height)"
    }

    static func decode(data: Data) throws -> WallpaperPage {
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw WallpaperAPIError.invalidPayload
        }

        let items = response.data.compactMap { remote in
            WallpaperItem(
                id: "wallhaven:\(remote.id)",
                source: .wallhaven,
                sourceID: remote.id,
                title: "Wallhaven \(remote.id)",
                // Wallhaven's `large` thumbnail is a fixed landscape crop and
                // cuts portrait wallpapers before they reach the UI. The
                // `original` thumbnail keeps the source aspect ratio; fall
                // back to `large` for older/incomplete API payloads.
                previewURL: remote.thumbs.original ?? remote.thumbs.large,
                originalURL: remote.path,
                sourcePageURL: remote.url,
                authorName: remote.uploader?.username,
                authorURL: nil,
                width: remote.dimensionX,
                height: remote.dimensionY,
                fileExtension: remote.path.pathExtension.isEmpty ? "jpg" : remote.path.pathExtension,
                licenseName: "版权以原作者页面为准",
                licenseURL: nil,
                isFavorite: false,
                localFileName: nil
            )
        }

        return WallpaperPage(
            items: items,
            page: response.meta.currentPage,
            hasNextPage: response.meta.currentPage < response.meta.lastPage
        )
    }

    private struct Response: Decodable {
        let data: [RemoteItem]
        let meta: Meta
    }

    private struct Meta: Decodable {
        let currentPage: Int
        let lastPage: Int

        enum CodingKeys: String, CodingKey {
            case currentPage = "current_page"
            case lastPage = "last_page"
        }
    }

    private struct RemoteItem: Decodable {
        let id: String
        let url: URL
        let path: URL
        let dimensionX: Int
        let dimensionY: Int
        let thumbs: Thumbnails
        let uploader: Uploader?

        enum CodingKeys: String, CodingKey {
            case id, url, path, thumbs, uploader
            case dimensionX = "dimension_x"
            case dimensionY = "dimension_y"
        }
    }

    private struct Thumbnails: Decodable {
        let large: URL
        let original: URL?
    }

    private struct Uploader: Decodable {
        let username: String?
    }
}
