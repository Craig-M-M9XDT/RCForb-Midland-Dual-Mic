import Foundation
import CryptoKit

public struct RemoteStation: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let host: String
    public let port: Int
    public let voipPort: Int
    public let online: Bool
    public let version: String
    public let radioModel: String
    public let country: String
    public let grid: String
    public let latitude: Double
    public let longitude: Double
    public let users: Int
    public let maxUsers: Int
}

public enum RemoteHamsProtocol {
    public static func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    // java.net.URLEncoder parity: space -> +; only ASCII letters, digits, . - _ * pass through.
    public static func formEncode(_ text: String) -> String {
        text.utf8.map { b in
            if b == 32 { return "+" }
            if (65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b) ||
                [UInt8(46),45,95,42].contains(b) { return String(UnicodeScalar(b)) }
            return String(format: "%%%02X", b)
        }.joined()
    }
    public static func loginBody(user: String, passwordMD5: String) -> Data {
        let encoded = formEncode(user)
        let double = md5(passwordMD5)
        let valid = md5(encoded + double)
        return Data("user=\(encoded)&pass=\(double)&valid=\(valid)&getkey=true".utf8)
    }
    public static func trackBody(user: String, passwordMD5: String, stationID: String?) -> Data {
        let encoded = formEncode(user)
        let double = md5(passwordMD5)
        let valid = md5(encoded + double)
        var text = "user=\(encoded)&pass=\(double)&varMe=valYou&logonline=true&valid=\(valid)"
        if let id = stationID { text += "&orbid=" + formEncode(id) }
        return Data(text.utf8)
    }
    private static func matches(_ pattern: String, _ input: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: input, range: NSRange(input.startIndex..., in: input)).compactMap {
            guard let range = Range($0.range(at: 1), in: input) else { return nil }
            return String(input[range])
        }
    }
    public static func parseStations(_ xml: String) -> [RemoteStation] {
        matches("<Radio>([\\s\\S]*?)</Radio>", xml).compactMap { block in
            func field(_ tag: String) -> String {
                matches("<\(tag)>([\\s\\S]*?)</\(tag)>", block).first?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            let id = field("OrbId"), host = field("Domain"), name = field("ServerName")
            guard !id.isEmpty, !host.isEmpty else { return nil }
            return RemoteStation(id: id, name: name.isEmpty ? "Unknown" : name,
                description: field("Message"), host: host, port: Int(field("Port")) ?? 4525,
                voipPort: Int(field("VoipPort")) ?? 4524, online: field("Online").lowercased() == "true",
                version: field("Version"), radioModel: field("RadioName"), country: field("Country"),
                grid: field("Grid"), latitude: Double(field("Latitude")) ?? 0,
                longitude: Double(field("Longitude")) ?? 0, users: Int(field("Users")) ?? 0,
                maxUsers: Int(field("MaxUsers")) ?? 0)
        }
    }
}

public enum RemoteHamsError: LocalizedError {
    case http(Int), invalidResponse, rejected(String), oversized
    public var errorDescription: String? {
        switch self {
        case .http(let status): return "RemoteHams HTTP error \(status)"
        case .invalidResponse: return "Invalid RemoteHams response"
        case .rejected(let message): return message
        case .oversized: return "RemoteHams response exceeds the expected size"
        }
    }
}

// Prevent redirects from forwarding login fields to a different host.
private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public final class RemoteHamsClient: @unchecked Sendable {
    private let session: URLSession
    private let loginURL = URL(string: "https://api.remotehams.com/v2/login.php")!
    // Exact Android source endpoint is HTTP. Only public lobby metadata uses it.
    private let feedURL = URL(string: "http://online.remotehams.com/xmlfeed.php")!
    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.httpCookieStorage = nil
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    private func request(_ req: URLRequest, limit: Int) async throws -> String {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw RemoteHamsError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw RemoteHamsError.http(http.statusCode) }
        guard data.count <= limit else { throw RemoteHamsError.oversized }
        guard let text = String(data: data, encoding: .utf8) else { throw RemoteHamsError.invalidResponse }
        return text
    }
    public func authenticate(user: String, passwordMD5: String) async throws {
        var req = URLRequest(url: loginURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = RemoteHamsProtocol.loginBody(user: user, passwordMD5: passwordMD5)
        let text = try await request(req, limit: 65536)
        guard text.hasPrefix("Valid") else {
            throw RemoteHamsError.rejected(String(text.prefix(512)).isEmpty ? "Login rejected" : String(text.prefix(512)))
        }
        // Do not log or expose the returned API key.
    }
    public func stations() async throws -> [RemoteStation] {
        let text = try await request(URLRequest(url: feedURL), limit: 8 * 1024 * 1024)
        return RemoteHamsProtocol.parseStations(text).filter(\.online).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
