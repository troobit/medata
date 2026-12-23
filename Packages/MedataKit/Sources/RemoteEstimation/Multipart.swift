import Foundation

/// A `multipart/form-data` body: the model host's request and its answer. Each part has a name and
/// a type.
struct Multipart: Equatable {
    struct Part: Equatable {
        var name: String
        var type: String
        var body: Data
    }

    var boundary: String
    var parts: [Part]

    var contentType: String {
        "multipart/form-data; boundary=\(boundary)"
    }

    var encoded: Data {
        var data = Data()
        for part in parts {
            data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(part.name)\"\r\n".utf8))
            data.append(Data("Content-Type: \(part.type)\r\n\r\n".utf8))
            data.append(part.body)
            data.append(Data("\r\n".utf8))
        }
        data.append(Data("--\(boundary)--\r\n".utf8))
        return data
    }

    /// The part named `name`, the first where several are.
    func part(_ name: String) -> Part? {
        parts.first { $0.name == name }
    }

    private static let lineEnd = Data("\r\n".utf8)
    private static let headersEnd = Data("\r\n\r\n".utf8)

    /// The parts of a multipart body under `contentType`'s boundary. Nil where the type is not
    /// multipart, the body does not end with the closing boundary, or a part has no name.
    static func read(_ body: Data, contentType: String) -> Multipart? {
        guard contentType.lowercased().hasPrefix("multipart/"), let boundary = parameter("boundary", in: contentType) else { return nil }
        let body = Data(body)
        let delimiter = Data("--\(boundary)".utf8)
        guard var at = body.range(of: delimiter)?.upperBound else { return nil }
        var parts: [Part] = []
        while true {
            let rest = body[at...]
            if rest.starts(with: Data("--".utf8)) { return Multipart(boundary: boundary, parts: parts) }
            guard rest.starts(with: lineEnd), let end = body.range(of: lineEnd + delimiter, in: at + 2..<body.endIndex) else { return nil }
            let part = body[at + 2..<end.lowerBound]
            guard let split = part.range(of: headersEnd) else { return nil }
            let headers = String(decoding: part[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let value = { (header: String) in
                headers.first { $0.lowercased().hasPrefix(header + ":") }.map { String($0.dropFirst(header.count + 1)) }
            }
            guard let name = value("content-disposition").flatMap({ parameter("name", in: $0) }) else { return nil }
            let type = value("content-type")?.trimmingCharacters(in: .whitespaces) ?? "application/octet-stream"
            parts.append(Part(name: name, type: type, body: Data(part[split.upperBound...])))
            at = end.upperBound
        }
    }

    /// A header's parameter, such as `boundary` in `multipart/form-data; boundary=x`, unquoted.
    private static func parameter(_ key: String, in header: String) -> String? {
        for item in header.split(separator: ";").dropFirst() {
            let pair = item.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2, pair[0].lowercased() == key {
                let value = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }
}
