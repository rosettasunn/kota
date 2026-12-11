import Foundation

@main
struct TokenTests {
    static func main() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("KotaTests-\(UUID())")
        try fm.createDirectory(at:tmp,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:tmp) }
        var c = Calendar(identifier:.gregorian)
        c.timeZone = TimeZone(secondsFromGMT:28800)!
        let now = ISO8601DateFormatter().date(from:"2026-12-03T07:20:00Z")!
        func write(_ file: String,_ rows:[String]) throws {
            let url = tmp.appendingPathComponent(file)
            try rows.joined(separator:"\n").write(to:url,atomically:true,encoding:.utf8)
            try fm.setAttributes([.modificationDate:now],ofItemAtPath:url.path)
        }
        func log(_ ts: String,_ type: String,_ payload: String) -> String {
            #"{"timestamp":"\#(ts)","type":"\#(type)","payload":\#(payload)}"#
        }
        let yesterday = "2026-12-02T15:59:55Z"
        let today = "2026-12-02T16:00:05Z"
        let prevMonth = "2026-11-30T15:59:50Z"
        func count(_ ts: String,_ all: Int,_ last: Int) -> String {
            log(ts,"event_msg",#"{"type":"token_count","info":{"total_token_usage":{"total_tokens":\#(all)},"last_token_usage":{"total_tokens":\#(last)}}}"#)
        }
        let astra = #"{"model":"gpt-6.2-astra","turn_id":"a"}"#
        let sol = #"{"model":"gpt-6.1-sol","turn_id":"s"}"#
        let a = log(prevMonth,"turn_context",astra)
        let startA = log(prevMonth,"event_msg",#"{"type":"task_started","turn_id":"a"}"#)
        let startS = log(today,"event_msg",#"{"type":"task_started","turn_id":"s"}"#)
        let completeS = log(today,"event_msg",#"{"type":"task_complete","turn_id":"s"}"#)
        try write("00-codex.jsonl",[a,startA,count(prevMonth,400,20),count(yesterday,410,10),
            startS,log(today,"turn_context",sol),count(today,430,20),count(today,430,20),
            count(today,450,12),completeS,count(today,455,5),log("2026-12-03T12:00:00Z","turn_context",sol),count("2026-12-03T12:00:00Z",500,45)])
        let h = readTokenHistory(.codex,now:now,directory:tmp,calendar:c)!
        precondition(h.period?.month == 55 && h.period?.today == 45)
        precondition(h.period?.byModel["gpt-6.2-astra"] == ModelUsage(today:0,month:10))
        precondition(h.period?.byModel["gpt-6.1-sol"] == ModelUsage(today:32,month:32))
        precondition(h.period?.byModel["未归因"] == ModelUsage(today:13,month:13))
        precondition(h.totals.reduce(0,+) == 75)
        precondition(readTokenHistory(.codex,now:now,directory:tmp,byteLimit:0,calendar:c) == nil)
        precondition(readTokenHistory(.agy,now:now,directory:tmp,calendar:c) == nil)
        let dupe = #"{"timestamp":"\#(today)","type":"assistant","message":{"id":"msg1","model":"claude-model","usage":{"input_tokens":10,"output_tokens":6,"cache_creation_input_tokens":2,"cache_read_input_tokens":3}}}"#
        let early = #"{"timestamp":"\#(today)","type":"assistant","message":{"id":"msg1","model":"claude-model","usage":{"input_tokens":10,"output_tokens":2,"cache_creation_input_tokens":2,"cache_read_input_tokens":3}}}"#
        try write("claude-1.jsonl",[early,dupe])
        try write("claude-2.jsonl",[dupe])
        let claude = readTokenHistory(.claude,now:now,directory:tmp,calendar:c)!
        precondition(claude.period?.today == 21 && claude.period?.month == 21)
        let fileSize = (try fm.attributesOfItem(atPath:tmp.appendingPathComponent("00-codex.jsonl").path)[.size] as! NSNumber).intValue
        try write("zz-extra.jsonl",[String(repeating:"x",count:150)])
        let bounded = readTokenHistory(.codex,now:now,directory:tmp,byteLimit:fileSize,calendar:c)!
        precondition(bounded.partial && bounded.period?.month == 55)
        print("PASS: UTC+8 day/month boundary, deduplication, model changes, no-data, incomplete scan, unknown attribution, future exclusion")
    }
}
