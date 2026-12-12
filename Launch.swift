import Foundation
import SwiftUI
import AppKit

@main
struct Launch {
    @MainActor static func main() {
        _ = signal(SIGPIPE, SIG_IGN)
        #if KOTA_SCREENSHOT
        if let i = CommandLine.arguments.firstIndex(of:"--render-panel"), CommandLine.arguments.count > i+1 {
            _ = NSApplication.shared
            let dir = URL(fileURLWithPath:CommandLine.arguments[i+1],isDirectory:true)
            let m = Meter()
            m.demo = true
            let unified = CommandLine.arguments.contains("--accounts")
            if unified {
                m.demoAccounts = true
                let b = Band(27, Date().addingTimeInterval(8900))!
                let both = CommandLine.arguments.contains("--all-accounts")
                m.extras.connected = both ? [.go,.deepseek] : [.go]
                if both {
                    m.extras.readings[.deepseek] = (.funds(available:true,entries:[Funds(currency:"CNY",total:Decimal(string:"78.30")!,grant:8,toppedUp:Decimal(string:"70.30")!)]),Date())
                }
                m.extras.readings[.go] = (.go(GoUsage(rolling:b,weekly:b,monthly:b)), Date())
            }
            for (scheme, name, base) in [(ColorScheme.light, "light", Color(red:0.955,green:0.965,blue:0.975)), (.dark, "dark", Color(red:0.104,green:0.122,blue:0.147))] {
                let plate = Panel(m:m, initialTokens:CommandLine.arguments.contains("--expanded"), previewLanguage:CommandLine.arguments.contains("--english") ? "en" : "zh-Hans",initialConnections:unified && !CommandLine.arguments.contains("--all-accounts"),initialExtraDetail:CommandLine.arguments.contains("--show-month") ? .go : nil)
                    .background(base,in:RoundedRectangle(cornerRadius:24))
                    .padding(15).environment(\.colorScheme,scheme)
                let render = ImageRenderer(content:plate)
                render.scale = 2
                guard let cg = render.cgImage else { fatalError("panel render failed") }
                let rep = NSBitmapImageRep(cgImage:cg)
                try! rep.representation(using:.png, properties:[:])!.write(to:dir.appendingPathComponent("Kota-panel-"+name+".png"))
            }
            return
        }
        #endif
        if CommandLine.arguments.contains("--capture-claude-statusline") {
            let d = FileHandle.standardInput.readDataToEndOfFile()
            if d.count <= 262_144, let q = claudeReading(d, now: Date()) {
                Store.write(q, Store.claude)
            }
        } else if CommandLine.arguments.contains("--self-test") {
            if Bundle.main.resourceURL.map({ FileManager.default.fileExists(atPath:$0.appendingPathComponent("BrandMarks").path) }) == true {
                precondition(KotaAssets.chatLight != nil && KotaAssets.chatDark != nil && KotaAssets.claude != nil && KotaAssets.gemini != nil)
                precondition(KotaAssets.openCodeLight != nil && KotaAssets.openCodeDark != nil && KotaAssets.deepSeek != nil)
            }
            precondition(KotaAssets.meter.isTemplate && Bundle.main.url(forResource:"Kota",withExtension:"icns") != nil)

            selfTest()
            try! ExtraReading.test()
            precondition(AccountChoice.pending(cli:[],api:[]) == AccountChoice.allCases)
            precondition(AccountChoice.pending(cli:[.codex,.agy],api:[.go]) == [.claude,.deepseek])
            precondition(AccountChoice.pending(cli:Set(Vendor.allCases),api:Set(ExtraProvider.allCases)).isEmpty)
            print("PASS: connected and addable providers are disjoint")
        } else if CommandLine.arguments.contains("--probe") {
            for v in Vendor.allCases {
                let r = loadVendor(v)
                print("\(v.rawValue): fiveHour=\(r.quota?.short != nil) weekly=\(r.quota?.week != nil) localTokens=\(r.history != nil) modelCount=\(r.history?.period?.byModel.count ?? 0) monthReady=\(r.history?.period != nil) hint=\(r.note ?? "ok")")
            }
        } else if CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) {
            fputs("Unsupported option.\n", stderr)
            exit(64)
        } else {
            QuotaApp.main()
        }
    }
    static func selfTest() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func o(_ s: String) -> Obj { object(Data(s.utf8))! }
        let x = codexReading(o(#"{"rateLimits":{"primary":{"windowDurationMins":10080,"usedPercent":25},"secondary":{"windowDurationMins":300,"usedPercent":81,"resetsAt":2000003000}}}"#), now: now)
        precondition(x?.week?.remaining == 75 && x?.short?.remaining == 19)
        precondition(x?.short?.reset?.timeIntervalSince1970 == 2_000_003_000)
        let y = codexReading(o(#"{"rateLimits":{"primary":{"windowDurationMins":10080,"usedPercent":100}}}"#), now: now)
        precondition(y?.week?.remaining == 0 && y?.short == nil)
        precondition(codexReading(o(#"{"rateLimits":{"primary":{"windowDurationMins":60,"usedPercent":8}}}"#), now: now)?.short == nil)
        precondition(codexReading(o(#"{"rateLimits":{"limitId":"luna","primary":{"windowDurationMins":300,"usedPercent":8}}}"#), now: now) == nil)
        let q = claudeReading(Data(#"{"rate_limits":{"five_hour":{"used_percentage":20.5,"resets_at":2000000400},"seven_day":{"used_percentage":0}}}"#.utf8), now: now)
        precondition(q?.short?.remaining == 79.5 && q?.week?.remaining == 100)
        precondition(claudeReading(Data(#"{"rate_limits":{"five_hour":{"used_percentage":true}}}"#.utf8), now: now) == nil)
        let g = agyReading(Data(#"{"models":[{"name":"Gemini Flash","weekly":{"remainingFraction":0.2}},{"name":"Gemini Pro","fiveHour":{"remainingPercent":75},"weekly":{"usedPercent":50}},{"name":"Other","fiveHour":{"remainingPercent":100}}]}"#.utf8), now:now)
        precondition(g?.short?.remaining == 75 && g?.week?.remaining == 50 && g?.scope == "Gemini Pro")
        let a = agyReading(Data(#"{"models":[{"name":"Gemini Flash","weekly":{"remainingFraction":0.2}},{"name":"Gemini Pro","fiveHour":{"remainingPercent":75}}]}"#.utf8), now:now)
        precondition(a?.short?.remaining == 75 && a?.week == nil)
        let agy = agyTextReading(Data("Gemini Models\tWeekly Limit Remaining\t19%\t2033-05-19T09:44:02Z\nClaude and GPT models\tFive Hour Limit Remaining\t100%\t2033-05-18T09:00:00Z\nGemini Models\tFive Hour Limit Remaining\t82%\t2033-05-18T09:44:02Z".utf8),now:now)
        precondition(agy?.short?.remaining == 82 && agy?.week?.remaining == 19 && agy?.week?.reset != nil)
        precondition(Band(-5,nil) == nil && Band(101,nil) == nil)
        print("PASS: quota normalization, window assignment, empty/bad input, model pool isolation")
    }
}
