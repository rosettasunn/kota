import Foundation
import Security

enum ExtraProvider: String, CaseIterable, Identifiable {
    case go, deepseek
    var id: String { rawValue }
    var title: String { self == .go ? "OpenCode Go" : "DeepSeek API" }
    var endpoint: URL {
        URL(string:self == .go ? "https://opencode.ai/inference/go/v1/usage" : "https://api.deepseek.com/user/balance")!
    }
}

enum ExtraSecrets {
    private static func query(_ p: ExtraProvider) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"dev.kota.meter.provider-keys",
         kSecAttrAccount as String:p.rawValue,
         kSecAttrSynchronizable as String:false]
    }
    static func load(_ p: ExtraProvider) throws -> String? {
        var request = query(p)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary,&value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data,
              let key = String(data:data,encoding:.utf8) else { throw ExtraError.keychain }
        return key
    }
    static func save(_ key: String,_ p: ExtraProvider) throws {
        let bytes = Data(key.utf8)
        let request = query(p)
        var status = SecItemUpdate(request as CFDictionary,[kSecValueData as String:bytes] as CFDictionary)
        if status == errSecItemNotFound {
            var entry = request
            entry[kSecValueData as String] = bytes
            status = SecItemAdd(entry as CFDictionary,nil)
        }
        guard status == errSecSuccess else { throw ExtraError.keychain }
    }
    static func remove(_ p: ExtraProvider) throws {
        let status = SecItemDelete(query(p) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ExtraError.keychain }
    }
}
struct GoUsage {
    let rolling: Band
    let weekly: Band
    let monthly: Band
}
struct Funds: Identifiable {
    var id: String { currency }
    let currency: String
    let total: Decimal
    let grant: Decimal
    let toppedUp: Decimal
}
enum ExtraReading {
    case go(GoUsage)
    case funds(available: Bool, entries:[Funds])
}
enum ExtraError: Error { case keychain, badKey, forbidden, rateLimited, malformed, unavailable }

func decodeExtra(_ d: Data, provider: ExtraProvider) throws -> ExtraReading {
    guard d.count < 262_144, let o = object(d) else { throw ExtraError.malformed }
    if provider == .go {
        guard let src = o["usage"] as? Obj else { throw ExtraError.malformed }
        func window(_ name: String) throws -> Band {
            guard let meter = src[name] as? Obj, let reset = date(meter["resetsAt"]),
                  let b = Band(numeric(meter["percent"]),reset) else { throw ExtraError.malformed }
            return b
        }
        return try .go(GoUsage(rolling:window("rolling"), weekly:window("weekly"), monthly:window("monthly")))
    }
    guard let available = o["is_available"] as? NSNumber, CFGetTypeID(available) == CFBooleanGetTypeID(),
          let entries = o["balance_infos"] as? [Obj], entries.count <= 20 else { throw ExtraError.malformed }
    func dec(_ x: Any?) throws -> Decimal {
        guard let s = x as? String, s.count <= 32,
              s.range(of:#"^-?\d+(\.\d+)?$"#,options:.regularExpression) != nil,
              let v = Decimal(string:s,locale:Locale(identifier:"en_US_POSIX")) else { throw ExtraError.malformed }
        return v
    }
    let balances = try entries.compactMap { b -> Funds? in
        guard let currency = b["currency"] as? String, ["CNY","USD"].contains(currency) else { return nil }
        return try Funds(currency:currency,total:dec(b["total_balance"]),grant:dec(b["granted_balance"]),toppedUp:dec(b["topped_up_balance"]))
    }
    guard Set(balances.map(\.currency)).count == balances.count else { throw ExtraError.malformed }
    return .funds(available:available.boolValue,entries:balances)
}

import CoreFoundation

private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
func validExtraKey(_ key: String) -> Bool {
    (8...512).contains(key.utf8.count) && key.utf8.allSatisfy { (33...126).contains($0) }
}
func readExtra(_ p: ExtraProvider, key: String) async throws -> ExtraReading {
    guard validExtraKey(key) else { throw ExtraError.badKey }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 12
    config.timeoutIntervalForResource = 16
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCache = nil
    config.urlCredentialStorage = nil
    let session = URLSession(configuration:config,delegate:NoRedirects(),delegateQueue:nil)
    defer { session.finishTasksAndInvalidate() }
    var request = URLRequest(url:p.endpoint,cachePolicy:.reloadIgnoringLocalCacheData)
    request.httpMethod = "GET"
    request.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
    request.setValue("application/json",forHTTPHeaderField:"Accept")
    let (data,response) = try await session.data(for:request)
    guard let http = response as? HTTPURLResponse else { throw ExtraError.unavailable }
    switch http.statusCode {
    case 200: return try decodeExtra(data,provider:p)
    case 401: throw ExtraError.badKey
    case 403: throw ExtraError.forbidden
    case 429: throw ExtraError.rateLimited
    default: throw ExtraError.unavailable
    }
}
extension ExtraReading {
    static func test() throws {
        let g = Data(#"{"usage":{"rolling":{"percent":31,"resetsAt":"2026-12-12T15:00:00.123Z"},"weekly":{"percent":100,"resetsAt":"2026-12-14T00:00:00Z"},"monthly":{"percent":0,"resetsAt":"2027-01-01T00:00:00Z"}}}"#.utf8)
        guard case let .go(x) = try decodeExtra(g,provider:.go) else { preconditionFailure() }
        precondition(x.rolling.remaining == 69 && x.weekly.remaining == 0 && x.monthly.remaining == 100)
        let d = Data(#"{"is_available":false,"balance_infos":[{"currency":"CNY","total_balance":"-0.03","granted_balance":"0.00","topped_up_balance":"-0.03"},{"currency":"USD","total_balance":"10.01","granted_balance":"2.01","topped_up_balance":"8.00"}]}"#.utf8)
        guard case let .funds(available,x) = try decodeExtra(d,provider:.deepseek) else { preconditionFailure() }
        precondition(!available && x.count == 2 && x[1].total == Decimal(string:"10.01")!)
        precondition((try? decodeExtra(d,provider:.go)) == nil && (try? decodeExtra(g,provider:.deepseek)) == nil)
        precondition(!validExtraKey("foo\r\nbar") && validExtraKey("test-key-123"))
        print("PASS: OpenCode Go windows, DeepSeek balances, invalid payloads and header input")
    }
}
