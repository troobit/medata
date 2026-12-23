import Foundation

/// Where a request to the model host may go: the phone's local network and nowhere else (15.4).
struct LocalAddress {
    /// The numeric addresses of a host name.
    typealias Resolver = @Sendable (String) async -> [String]

    /// The URL of the host's one route, or nothing where the address is not on the local network.
    /// A `.local` name is found on the local network itself. Any other name must resolve to local
    /// addresses only, and the request is sent to the address that was checked.
    static func url(for address: String, resolve: Resolver) async -> URL? {
        guard var url = URLComponents(string: "http://\(address.trimmingCharacters(in: .whitespacesAndNewlines))"),
              let host = url.host, !host.isEmpty, url.path.isEmpty || url.path == "/", url.user == nil, url.query == nil, url.fragment == nil
        else { return nil }
        url.path = "/v1/shape"
        let name = host.lowercased()
        if !(name.hasSuffix(".local") || name.hasSuffix(".local.")) {
            let addresses = await resolve(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")))
            guard !addresses.isEmpty, addresses.allSatisfy(isLocal) else { return nil }
            if let checked = addresses.first(where: { !$0.contains(":") }) { url.host = checked }
        }
        return url.url
    }

    /// Whether a numeric address is private (10/8, 172.16/12, 192.168/16) or link-local (169.254/16, fe80::/10).
    static func isLocal(_ address: String) -> Bool {
        if address.contains(":") {
            guard let first = address.split(separator: ":", omittingEmptySubsequences: false).first, let group = UInt16(first, radix: 16) else { return false }
            return group & 0xFFC0 == 0xFE80
        }
        let bytes = address.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard bytes.count == 4, let a = bytes[0], let b = bytes[1], bytes[2] != nil, bytes[3] != nil else { return false }
        return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 169 && b == 254)
    }

    /// The system's answer for a name or a numeric address.
    static let system: Resolver = { host in
        await withCheckedContinuation { continuation in
            // `getaddrinfo` blocks, so it is kept off the cooperative threads.
            DispatchQueue.global(qos: .userInitiated).async {
                var hints = addrinfo()
                hints.ai_socktype = SOCK_STREAM
                var list: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(host, nil, &hints, &list) == 0 else { return continuation.resume(returning: []) }
                defer { freeaddrinfo(list) }
                var addresses: [String] = []
                var next = list
                while let entry = next {
                    var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 {
                        addresses.append(String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
                    }
                    next = entry.pointee.ai_next
                }
                continuation.resume(returning: addresses)
            }
        }
    }
}
