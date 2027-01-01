import Foundation

struct HTTPRequestError: Error {
    let message: String
}

struct HTTPRequestHead {
    let method: String
    let components: URLComponents
    let headers: [String: String]

    var query: [String: String] {
        Dictionary(
            (components.queryItems ?? []).compactMap { item -> (String, String)? in
                item.value.map { (item.name, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    static func parse(_ data: Data) throws(HTTPRequestError) -> Self {
        guard let head = String(data: data, encoding: .utf8) else {
            throw HTTPRequestError(message: "无效请求")
        }
        let lines = head.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else {
            throw HTTPRequestError(message: "无效请求")
        }
        let first = firstLine.split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1."),
              let components = URLComponents(string: "http://localhost" + first[1])
        else {
            throw HTTPRequestError(message: "无效请求")
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else {
                throw HTTPRequestError(message: "无效请求头")
            }
            let name = line[..<colon].lowercased()
            if headers[name] != nil {
                throw HTTPRequestError(message: "重复请求头")
            }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return Self(method: String(first[0]), components: components, headers: headers)
    }
}

struct HTTPDownloadRange: Equatable {
    let start: Int64
    let end: Int64

    static func parse(_ range: String, total: Int64) -> Self? {
        guard range.hasPrefix("bytes="), !range.contains(",") else { return nil }
        let parts = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let last = total - 1
        if parts[0].isEmpty {
            guard let suffix = Int64(parts[1]), suffix > 0 else { return nil }
            return Self(start: max(0, total - suffix), end: last)
        }
        guard let start = Int64(parts[0]), start >= 0 else { return nil }
        if parts[1].isEmpty {
            return Self(start: start, end: last)
        }
        guard let end = Int64(parts[1]), end >= start else { return nil }
        return Self(start: start, end: min(end, last))
    }
}
