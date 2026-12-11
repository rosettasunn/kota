import Foundation

struct ModelUsage: Codable, Equatable, Sendable {
    var today = 0
    var month = 0
}
struct TokenPeriod: Codable, Equatable, Sendable {
    let monthStart: Date
    let byModel: [String: ModelUsage]
    var month: Int { byModel.values.reduce(0) { $0 + $1.month } }
    var today: Int { byModel.values.reduce(0) { $0 + $1.today } }
}
private struct TokenEvent {
    let date: Date
    let model: String
    let count: Int
}
func modelKey(_ raw: Any?) -> String {
    guard let value = raw as? String, !value.isEmpty, value.utf8.count <= 100,
          value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,47,58,95].contains($0) })
    else { return "未归因" }
    return value
}
func modelTitle(_ key: String) -> String {
    let names = ["astra":"Astra","sol":"Sol","neon":"Neon","hydrogen":"Hydrogen"]
    // Keep version, suffixes and distinct IDs intact rather than merging families.
    return key.split(separator:"-",omittingEmptySubsequences:false).map { part in
        names[part.lowercased()] ?? String(part)
    }.joined(separator:"-")
}
private func usageCount(_ val: Any?) -> Int? {
    guard let n = numeric(val), n >= 0, n < 1e12, n.rounded() == n else { return nil }
    return Int(n)
}
func readTokenHistory(_ v: Vendor, now: Date, directory: URL? = nil,
                      byteLimit: Int = 128_000_000, calendar c: Calendar = .current) -> History? {
    guard v != .agy else { return nil }
    let fm = FileManager.default
    let dir = directory ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(v == .codex ? ".codex/sessions" : ".claude/projects")
    let keys: Set<URLResourceKey> = [.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]
    var partial = false
    guard let files = fm.enumerator(at: dir, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles], errorHandler: { _,_ in partial = true; return true }) else { return nil }
    let today = c.startOfDay(for: now)
    guard let chartStart = c.date(byAdding: .day, value: -6, to: today),
          let monthStart = c.dateInterval(of:.month,for:now)?.start else { return nil }
    let start = min(chartStart,monthStart)
    var targets: [(URL,Int,Date)] = []
    for case let u as URL in files {
        guard u.pathExtension == "jsonl", let r = try? u.resourceValues(forKeys: keys), r.isRegularFile == true,
              r.isSymbolicLink != true, let modified = r.contentModificationDate, modified >= start, let size = r.fileSize, size > 0 else { continue }
        targets.append((u,size,modified))
    }
    targets.sort { lhs,rhs in lhs.2 == rhs.2 ? lhs.0.path < rhs.0.path : lhs.2 > rhs.2 }
    if targets.count > 384 { partial = true }
    let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
    let plain = ISO8601DateFormatter()
    func timestamp(_ obj: Obj) -> Date? {
        guard let s = obj["timestamp"] as? String else { return nil }
        return fractional.date(from:s) ?? plain.date(from:s)
    }
    var totals = Array(repeating: 0, count: 7)
    var models: [String:ModelUsage] = [:]
    var bytes = 0, observed = false
    var claudeEvents: [String:TokenEvent] = [:]
    let countMarker = Data("\"token_count\"".utf8)
    let contextMarker = Data("\"turn_context\"".utf8)
    let startMarker = Data("\"task_started\"".utf8)
    let endMarker = Data("\"task_complete\"".utf8)
    let usageMarker = Data("\"usage\"".utf8)
    let assistantMarker = Data("\"assistant\"".utf8)
    func accumulate(_ e: TokenEvent) {
        guard e.date >= start, e.date <= now else { return }
        observed = true
        let day = c.startOfDay(for:e.date)
        if day >= chartStart, let i = c.dateComponents([.day],from:chartStart,to:day).day, totals.indices.contains(i) {
            totals[i] += e.count
        }
        if day >= monthStart {
            var m = models[e.model,default:ModelUsage()]
            m.month += e.count
            if day == today { m.today += e.count }
            models[e.model] = m
        }
    }
    for (u,size,_) in targets.prefix(384) {
        guard size <= 32_000_000, bytes + size <= byteLimit,
              let d = try? Data(contentsOf:u) else { partial = true; continue }
        bytes += size
        var prior: Int?
        var activeModel = "未归因"
        var activeTurn: String?
        for line in d.split(separator:10) {
            if v == .codex {
                let isCount = line.range(of:countMarker) != nil
                guard isCount || line.range(of:contextMarker) != nil || line.range(of:startMarker) != nil || line.range(of:endMarker) != nil else { continue }
                guard line.count < 1_000_000 else { if isCount { partial = true }; continue }
                guard let o = object(Data(line)), let p = o["payload"] as? Obj else { continue }
                if (o["type"] as? String) == "turn_context" {
                    activeTurn = p["turn_id"] as? String
                    activeModel = modelKey(p["model"])
                    continue
                }
                guard (o["type"] as? String) == "event_msg", let type = p["type"] as? String else { continue }
                if type == "task_started" {
                    let current = p["turn_id"] as? String
                    if current == nil || current != activeTurn { activeModel = "未归因"; activeTurn = current }
                    continue
                }
                if type == "task_complete" {
                    if activeTurn == nil || (p["turn_id"] as? String) == activeTurn { activeModel = "未归因"; activeTurn = nil }
                    continue
                }
                guard type == "token_count", let info = p["info"] as? Obj,
                      let running = usageCount((info["total_token_usage"] as? Obj)?["total_tokens"]) else { continue }
                let last = usageCount((info["last_token_usage"] as? Obj)?["total_tokens"])
                let diff: Int?
                if let prior, running >= prior { diff = running-prior }
                else { diff = last; if last == nil { partial = true } }
                prior = running
                guard let diff, let time = timestamp(o) else { continue }
                let attributed = min(last ?? diff,diff)
                accumulate(TokenEvent(date:time, model:activeModel, count:attributed))
                if diff > attributed { accumulate(TokenEvent(date:time, model:"未归因", count:diff-attributed)) }
            } else {
                guard line.range(of:usageMarker) != nil, line.range(of:assistantMarker) != nil else { continue }
                guard line.count < 1_000_000 else { partial = true; continue }
                guard let o = object(Data(line)), let time = timestamp(o), time >= start, time <= now,
                      (o["type"] as? String) == "assistant", let m = o["message"] as? Obj, let usage = m["usage"] as? Obj,
                      let id = m["id"] as? String, !id.isEmpty,
                      let output = usageCount(usage["output_tokens"]), let input = usageCount(usage["input_tokens"]) else { continue }
                let n = input + output + (usageCount(usage["cache_creation_input_tokens"]) ?? 0) + (usageCount(usage["cache_read_input_tokens"]) ?? 0)
                if let prev = claudeEvents[id] {
                    if n > prev.count { claudeEvents[id] = TokenEvent(date:min(time,prev.date),model:modelKey(m["model"]),count:n) }
                } else {
                    claudeEvents[id] = TokenEvent(date:time,model:modelKey(m["model"]),count:n)
                }
            }
        }
    }
    for e in claudeEvents.values { accumulate(e) }
    return observed ? History(day:today,totals:totals,partial:partial,period:TokenPeriod(monthStart:monthStart,byModel:models)) : nil
}
