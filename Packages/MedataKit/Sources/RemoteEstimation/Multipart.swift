import Foundation

/// A `multipart/form-data` body: named parts, each with its bytes.
struct Multipart {
    struct Part {
        var name: String
        var type: String
        var body: Data
    }

    var parts: [Part]

    func encoded(boundary: String) -> Data {
        var body = Data()
        for part in parts {
            body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(part.name)\"; filename=\"\(part.name)\"\r\n".utf8)
            body += Data("Content-Type: \(part.type)\r\n\r\n".utf8) + part.body + Data("\r\n".utf8)
        }
        return body + Data("--\(boundary)--\r\n".utf8)
    }

    init(_ parts: [Part]) {
        self.parts = parts
    }

    /// The parts of a body; nothing where its content type names no boundary or it is cut short.
    init?(_ body: Data, contentType: String) {
        guard let boundary = Self.parameter("boundary", of: contentType) else { return nil }
        let body = Data(body)
        let (delimiter, blank) = (Data("--\(boundary)".utf8), Data("\r\n\r\n".utf8))
        guard var at = body.range(of: delimiter)?.upperBound else { return nil }
        parts = []
        while true {
            if body[at...].starts(with: Data("--".utf8)) { return }
            guard let head = body.range(of: blank, in: at..<body.endIndex),
                  let end = body.range(of: Data("\r\n".utf8) + delimiter, in: head.upperBound..<body.endIndex)
            else { return nil }
            var part = Part(name: "", type: "", body: Data(body[head.upperBound..<end.lowerBound]))
            for line in String(decoding: body[at..<head.lowerBound], as: UTF8.self).split(separator: "\r\n") {
                let field = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard field.count == 2 else { continue }
                switch field[0].lowercased() {
                case "content-disposition": part.name = Self.parameter("name", of: field[1]) ?? ""
                case "content-type": part.type = field[1]
                default: break
                }
            }
            parts.append(part)
            at = end.upperBound
        }
    }

    func body(_ name: String) -> Data? {
        parts.first { $0.name == name }?.body
    }

    /// The value of `name=value` or `name="value"` in a header.
    private static func parameter(_ name: String, of header: String) -> String? {
        header.split(separator: ";").lazy.map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.lowercased().hasPrefix("\(name)=") }
            .map { $0.dropFirst(name.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
    }
}
