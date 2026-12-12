import Foundation
import CoreFoundation

enum Vendor: String, CaseIterable, Codable, Identifiable {
    case codex, claude, agy
    var id: Self { self }
    var title: String { switch self { case .codex: "ChatGPT"; case .claude: "Claude"; case .agy: "Gemini" } }
    var source: String { switch self { case .codex: "Codex"; case .claude: "Claude Code"; case .agy: "Antigravity" } }
    var glyph: String { switch self { case .codex: "circle.hexagongrid.fill"; case .claude: "sun.max"; case .agy: "sparkle" } }
}
struct Band: Codable, Equatable {
    let used: Double
    let reset: Date?
    var remaining: Double { 100 - used }
    init?(_ used: Double?, _ reset: Date?) {
        guard let used, used.isFinite, (0...100).contains(used) else { return nil }
        self.used = used; self.reset = reset
    }
}
struct Reading: Codable, Equatable {
    let time: Date
    var short: Band?
    var week: Band?
    var scope: String?
}
struct History: Codable, Equatable {
    let day: Date
    let totals: [Int]  // oldest first
    let partial: Bool
    var period: TokenPeriod? = nil
}
struct QuotaState: Codable {
    var quota: [Vendor: Reading] = [:]
    var tokens: [Vendor: History] = [:]
}
typealias Obj = [String: Any]
func object(_ data: Data) -> Obj? { (try? JSONSerialization.jsonObject(with: data)) as? Obj }
func numeric(_ x: Any?) -> Double? {
    guard let n = x as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
    return n.doubleValue
}
func date(_ x: Any?) -> Date? {
    if let n = numeric(x), n > 0, n < 32_503_680_000 { return Date(timeIntervalSince1970: n) }
    guard let s = x as? String else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}
func codexReading(_ result: Obj, now: Date) -> Reading? {
    guard let limits = (result["rateLimitsByLimitId"] as? Obj)?["codex"] as? Obj ?? result["rateLimits"] as? Obj,
          (limits["limitId"] as? String ?? "codex") == "codex" else { return nil }
    var reading = Reading(time: now, scope: "Codex 订阅额度")
    for key in ["primary", "secondary"] {
        guard let o = limits[key] as? Obj, let band = Band(numeric(o["usedPercent"]), date(o["resetsAt"])) else { continue }
        switch numeric(o["windowDurationMins"]) { case 300: reading.short = band; case 10080: reading.week = band; default: break }
    }
    return reading
}
func claudeReading(_ data: Data, now: Date) -> Reading? {
    guard let limits = object(data)?["rate_limits"] as? Obj else { return nil }
    func read(_ key: String) -> Band? {
        guard let o = limits[key] as? Obj else { return nil }
        return Band(numeric(o["used_percentage"]), date(o["resets_at"]))
    }
    let reading = Reading(time: now, short: read("five_hour"), week: read("seven_day"), scope: "Claude Code 状态栏快照")
    return reading.short == nil && reading.week == nil ? nil : reading
}
// Normalizes known agy quota fields without mixing different model pools.
func agyReading(_ data: Data, now: Date) -> Reading? {
    func key(_ raw: String) -> String { raw.lowercased().filter { $0.isLetter || $0.isNumber } }
    let raw = try? JSONSerialization.jsonObject(with: data)
    var candidates: [(Int, Reading)] = []
    func visit(_ node: Any, label: String?, depth: Int) {
        guard depth < 10 else { return }
        if let a = node as? [Any] { for e in a.prefix(80) { visit(e, label: label, depth: depth+1) }; return }
        guard let d = node as? Obj else { return }
        let values = d.reduce(into: Obj()) { $0[key($1.key)] = $1.value }
        let name = (values["displayname"] ?? values["modelname"] ?? values["modelid"] ?? values["name"] ?? values["id"]) as? String ?? label
        func band(_ thing: Any?) -> Band? {
            guard let b = thing as? Obj else { return nil }
            let x = b.reduce(into: Obj()) { $0[key($1.key)] = $1.value }
            let remaining = numeric(x["remainingpercent"] ?? x["remainingpercentage"]) ?? numeric(x["remainingfraction"]).flatMap { (0...1).contains($0) ? $0 * 100 : nil }
            return Band(numeric(x["usedpercent"] ?? x["usedpercentage"]) ?? remaining.map { 100 - $0 }, date(x["resetsat"] ?? x["resettime"]))
        }
        var short = band(values["fivehour"] ?? values["fivehourquota"] ?? values["5h"])
        var week = band(values["weekly"] ?? values["weeklyquota"] ?? values["sevenday"] ?? values["7d"])
        if let windows = (values["windows"] ?? values["quotawindows"]) as? [Obj] {
            for w in windows {
                let fields = w.reduce(into: Obj()) { $0[key($1.key)] = $1.value }
                let duration = numeric(fields["windowdurationmins"] ?? fields["durationminutes"])
                if duration == 300 { short = band(w) }
                if duration == 10080 { week = band(w) }
            }
        }
        if (short != nil || week != nil), let name, key(name).contains("gemini") {
            let n = key(name)
            let priority = n.contains("pro") ? 10 : (n.contains("flash") ? 5 : 1)
            candidates.append((priority + (short != nil && week != nil ? 20 : 0),
                               Reading(time: now, short: short, week: week, scope: String(name.prefix(70)))))
        }
        for k in d.keys.sorted() {
            if let v = d[k] { visit(v, label: key(k).contains("gemini") ? k : name, depth: depth+1) }
        }
    }
    if let raw { visit(raw, label: nil, depth: 0) }
    return candidates.enumerated().max { a,b in a.element.0 == b.element.0 ? a.offset > b.offset : a.element.0 < b.element.0 }?.element.1
}
func agyTextReading(_ data: Data, now: Date) -> Reading? {
    guard let s = String(data: data, encoding: .utf8) else { return nil }
    var result = Reading(time: now, scope: "Antigravity · Gemini Models")
    for line in s.split(whereSeparator: \.isNewline) {
        let row = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
        guard row.count == 4, row[0] == "Gemini Models", row[2].hasSuffix("%"),
              let remaining = Double(row[2].dropLast()), let b = Band(100 - remaining, date(row[3])) else { continue }
        if row[1] == "Five Hour Limit Remaining" { result.short = b }
        if row[1] == "Weekly Limit Remaining" { result.week = b }
    }
    return result.short == nil && result.week == nil ? nil : result
}
enum Store {
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Kota")
    static let cache = dir.appendingPathComponent("cache.json")
    static let claude = dir.appendingPathComponent("claude-quota.json")
    static func read<T: Decodable>(_ t: T.Type, _ url: URL) -> T? {
        guard let d = try? Data(contentsOf: url), d.count < 262_144 else { return nil }
        return try? JSONDecoder().decode(t, from: d)
    }
    static func write<T: Encodable>(_ v: T, _ url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let d = try? JSONEncoder().encode(v) { try? d.write(to: url, options: .atomic) }
    }
}
enum Tools {
    static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }
    static func paths(_ name: String) -> [String] {
        let nvm = home + "/.nvm/versions/node"
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        let dirs = [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", home + "/.bun/bin", home + "/.volta/bin"] + versions.map { nvm + "/" + $0 + "/bin" }
        let paths = dirs.map { $0 + "/" + name }
        return paths.filter { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static func run(_ name: String, _ args: [String], rpc: Bool = false) -> (Data?, String?) {
        guard let path = paths(name).first else { return (nil, "未找到 \(name)") }
        let p = Process(); let input = Pipe()
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AIQuota-\(UUID().uuidString)")
        let fm = FileManager.default
        guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])) != nil else { return (nil, "无法创建临时目录") }
        defer { try? fm.removeItem(at: folder) }
        let url = folder.appendingPathComponent("output")
        _ = fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        guard let out = try? FileHandle(forWritingTo: url) else { return (nil, "无法读取 CLI 输出") }
        defer { try? out.close() }
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.currentDirectoryURL = folder; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        p.standardInput = rpc ? input : FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment.filter { ["HOME","USER","LOGNAME","TMPDIR","LANG","LC_ALL","LC_CTYPE","SHELL"].contains($0.key) }
        env["PATH"] = ([URL(fileURLWithPath: path).deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]).joined(separator: ":")
        p.environment = env
        do { try p.run() } catch { return (nil, "无法启动 \(name)") }
        defer {
            if rpc { try? input.fileHandleForWriting.close() }
            if p.isRunning { p.terminate() }
            for _ in 0..<5 { if !p.isRunning { break }; Thread.sleep(forTimeInterval: 0.02) }
            if p.isRunning { _ = kill(p.processIdentifier, SIGKILL) }
            p.waitUntilExit()
        }
        func send(_ s: String) { try? input.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8)) }
        if rpc { send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"aiquota_macos","title":"Kota","version":"0.4.2"}}}"#) }
        var initialized = false
        let deadline = ProcessInfo.processInfo.systemUptime + (name == "agy" ? 22 : 8)
        repeat {
            let size = ((try? fm.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
            if size > 2_000_000 { return (nil, "CLI 输出过大") }
            if let d = try? Data(contentsOf: url), !d.isEmpty {
                if !rpc && !p.isRunning { return p.terminationStatus == 0 ? (d, nil) : (nil, "\(name) 暂不可读") }
                if rpc {
                    for l in d.split(separator: 10) {
                        guard let o = object(Data(l)), let id = numeric(o["id"]) else { continue }
                        if id == 1, !initialized {
                            guard o["result"] != nil else { return (nil, "Codex 接口初始化失败") }
                            initialized = true
                            send(#"{"method":"initialized","params":{}}"#)
                            send(#"{"id":2,"method":"account/rateLimits/read"}"#)
                        }
                        if id == 2 { return o["result"] == nil ? (nil, "Codex 额度不可读，请检查登录") : (Data(l), nil) }
                    }
                }
            }
            if !p.isRunning { return (nil, "\(name) 未返回用量") }
            Thread.sleep(forTimeInterval: 0.06)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return (nil, "\(name) 查询超时")
    }
}
struct ResultRow: Sendable {
    let vendor: Vendor
    var quota: Reading? = nil
    var history: History? = nil
    var note: String? = nil
}
func loadVendor(_ v: Vendor) -> ResultRow {
    let now = Date()
    var row = ResultRow(vendor: v, history: readTokenHistory(v, now: now))
    switch v {
    case .codex:
        let (d, err) = Tools.run("codex", ["app-server","--listen","stdio://"], rpc: true)
        if let d, let result = object(d)?["result"] as? Obj { row.quota = codexReading(result, now: now) }
        row.note = err ?? (row.quota == nil ? "Codex 未返回可识别的额度" : nil)
    case .claude:
        row.quota = Store.read(Reading.self, Store.claude)
        if row.quota == nil { row.note = "接入 Claude Code 状态栏后更新" }
    case .agy:
        // The documented /usage slash command is handled locally by the CLI; no model prompt is sent.
        let (d, err) = Tools.run("agy", ["-p","/usage"])
        if let d { row.quota = agyTextReading(d, now: now) ?? agyReading(d, now: now) }
        row.note = err ?? (row.quota == nil ? "agy 未返回可识别的 Gemini 额度" : nil)
    }
    return row
}
