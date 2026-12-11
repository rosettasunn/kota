import SwiftUI
import AppKit
import Charts

@MainActor
final class Meter: ObservableObject {
    @Published var state: QuotaState
    @Published var busy = false
    @Published var demo = false
    @Published var notes: [Vendor:String] = [:]
    @Published var checked: Date?
    init() { state = Store.read(QuotaState.self, Store.cache) ?? QuotaState() }
    func refresh(force: Bool = false) {
        guard !busy, !demo else { return }
        if !force, let checked, Date().timeIntervalSince(checked) < 300 { return }
        busy = true
        Task {
            await withTaskGroup(of: ResultRow.self) { group in
                for v in Vendor.allCases { group.addTask { loadVendor(v) } }
                for await r in group {
                    if let q = r.quota { state.quota[r.vendor] = q }
                    if let h = r.history { state.tokens[r.vendor] = h }
                    notes[r.vendor] = r.note
                }
            }
            Store.write(state, Store.cache)
            checked = Date()
            busy = false
        }
    }
    func reading(_ v: Vendor) -> Reading? {
        guard demo else { return state.quota[v] }
        let now = Date()
        let sample: [Vendor:(Double, Double, Double, Double)] = [.codex:(28,55,7600,153000), .claude:(84,67,4300,250000), .agy:(38,23,10500,391000)]
        guard let (a,b,c,d) = sample[v] else { return nil }
        return Reading(time: now, short: Band(a, now.addingTimeInterval(c)), week: Band(b, now.addingTimeInterval(d)), scope: nil)
    }
    func history(_ v: Vendor) -> History? {
        guard demo else { return state.tokens[v] }
        let x: [Vendor:Int] = [.codex:128_420,.claude:267_300,.agy:64_180]
        let n = x[v] ?? 0
        let now = Date(), calendar = Calendar.current
        let day = calendar.startOfDay(for:now)
        let month = calendar.dateInterval(of:.month,for:now)!.start
        let keys = v == .codex ? ["gpt-astra","gpt-sol"] : v == .agy ? ["gemini-neon","gemini-hydrogen"] : ["Claude"]
        var models: [String:ModelUsage] = [keys[0]:ModelUsage(today:keys.count == 1 ? n : n/3,month:n*4)]
        if keys.count == 2 { models[keys[1]] = ModelUsage(today:n-n/3,month:n*7) }
        return History(day:day, totals:[n/4,n/3,n/8,n*2/3,n/2,n*4/5,n], partial:false,
                       period:TokenPeriod(monthStart:month,byModel:models))
    }
    func period(_ v: Vendor) -> (TokenPeriod, History)? {
        guard let h = history(v), let p = h.period, let month = Calendar.current.dateInterval(of:.month,for:Date())?.start,
              month == p.monthStart else { return nil }
        return (p,h)
    }
}

struct Panel: View {
    @ObservedObject var m: Meter
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var detail: Vendor?
    @State var guide = false
    @State var showTokens: Bool
    init(m: Meter, initialTokens: Bool = false) {
        self.m = m
        _showTokens = State(initialValue:initialTokens)
    }
    let col: CGFloat = 124
    let account: CGFloat = 129
    let spacing: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(spacing: spacing) {
                Text("账户").frame(width: account,alignment:.leading)
                Text("5 小时").frame(width: col,alignment:.leading)
                Text("每周").frame(width: col,alignment:.leading)
            }.font(.system(size:10, weight:.medium)).foregroundStyle(.secondary)
            .padding(.bottom,8).accessibilityHidden(true)
            ForEach(Vendor.allCases) { v in
                Divider().opacity(0.56)
                row(v).padding(.vertical,11)
                if detail == v { details(v).padding(.bottom,12).transition(.opacity.combined(with:.move(edge:.top))) }
            }
            Divider().opacity(0.56)
            tokenSummary.padding(.vertical,9)
            if showTokens { tokenDetails.padding(.bottom,9) }
            Divider().opacity(0.56)
            footer.padding(.top,10)
            if guide { instructions.padding(.top,9) }
        }
        // MenuBarExtra owns the only material and corner radius.
        // A nested glass shape would paint a second, differently rounded edge.
        .padding(.horizontal, 17)
        .padding(.vertical, 15)
        .fixedSize(horizontal:true,vertical:true)
        .onAppear { m.refresh() }
    }
    var header: some View {
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:3) {
                Text("Kota").font(.system(size:19,weight:.semibold))
                Text(m.demo ? "示例数据 · 不代表账户" : "订阅余量 · 本机 Token")
                    .font(.system(size:10)).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            if m.busy { ProgressView().controlSize(.small).scaleEffect(0.72).accessibilityLabel("正在刷新") }
            Button { m.refresh(force:true) } label: {
                Image(systemName:"arrow.clockwise").frame(width:29,height:27)
            }.buttonStyle(.plain).background(.primary.opacity(0.06),in:Capsule())
             .disabled(m.busy || m.demo).accessibilityLabel("刷新用量").help("刷新用量")
        }.padding(.bottom,17)
    }
    func row(_ v: Vendor) -> some View {
        let q = m.reading(v)
        return HStack(spacing:spacing) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration:0.22)) { detail = detail == v ? nil : v }
            } label: {
                HStack(spacing:7) {
                    ProviderMark(vendor: v).frame(width:24,height:26).accessibilityHidden(true)
                    VStack(alignment:.leading,spacing:3) {
                        HStack(spacing:4) {
                            Text(v.title).font(.system(size:12,weight:.semibold))
                            Image(systemName:detail == v ? "chevron.up" : "chevron.down")
                                .font(.system(size:7,weight:.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        Text(v.source).font(.system(size:9)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).frame(width:account,alignment:.leading).help(v.source + "详情")
            quota(q?.short, q?.time, name:"5 小时")
            quota(q?.week, q?.time, name:"每周")
        }
    }
    func quota(_ band: Band?, _ time: Date?, name: String) -> some View {
        let expired = band?.reset.map { $0 <= Date() } ?? false
        let stale = !m.demo && (expired || (time.map { Date().timeIntervalSince($0)>900 } ?? false))
        let value = expired ? nil : band?.remaining
        let low = (value ?? 100) <= 20
        return VStack(alignment:.leading,spacing:5) {
            HStack(spacing:6) {
                GeometryReader { proxy in
                    ZStack(alignment:.leading) {
                        Capsule().fill(.primary.opacity(0.12))
                        if let v = value {
                            Capsule().fill(low ? Color.orange.opacity(stale ? 0.48 : 0.92) : Color.accentColor.opacity(stale ? 0.43 : 0.84))
                                .frame(width:proxy.size.width * v/100)
                        }
                    }
                }.frame(height:6)
                Text(value.map { "\(Int($0.rounded()))%" } ?? "—")
                    .font(.system(size:10,weight:.regular,design:.monospaced)).foregroundStyle(.secondary)
                    .frame(width:32,alignment:.trailing)
            }
            Text(expired ? "已到重置时间" : (band?.reset.map(resetLabel) ?? (band == nil ? "未提供" : "重置时间未提供")) + (stale ? " · 旧" : ""))
                .lineLimit(1).font(.system(size:9)).foregroundStyle(.secondary)
        }.frame(width:col)
         .accessibilityElement(children:.ignore)
         .accessibilityLabel("\(name)剩余额度")
         .accessibilityValue(value.map { "\(Int($0.rounded()))%\((stale ? "，旧数据" : ""))" } ?? "未提供")
         .help(band?.reset?.formatted(date:.complete,time:.shortened) ?? "重置时间未提供")
    }
    func resetLabel(_ reset: Date) -> String {
        if Calendar.current.isDateInToday(reset) { return "今天 " + reset.formatted(.dateTime.hour().minute()) }
        return reset.formatted(.dateTime.month(.defaultDigits).day().hour().minute())
    }
    func details(_ v: Vendor) -> some View {
        let h = m.history(v)
        let q = m.reading(v)
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(q?.scope ?? v.source).font(.system(size:11,weight:.semibold)).lineLimit(1)
                Spacer()
                if let q { Text("额度快照 " + q.time.formatted(.dateTime.month(.defaultDigits).day().hour().minute())).font(.system(size:9)).foregroundStyle(.secondary) }
            }
            if let note = m.notes[v], !m.demo { Text(note).font(.system(size:10)).foregroundStyle(.secondary) }
            if let h, h.totals.count == 7 {
                Chart(Array(h.totals.enumerated()),id:\.offset) { x in
                    BarMark(x:.value("日期",x.offset),y:.value("Token",x.element))
                        .foregroundStyle(Color.accentColor.opacity(x.offset == 6 ? 0.85 : 0.45))
                        .cornerRadius(2)
                }.chartLegend(.hidden).chartXAxis(.hidden).chartYAxis(.hidden).frame(height:35)
                 .accessibilityLabel("过去七天本机 Token")
                Text((h.partial ? "部分日志 · " : "") + "7 日本机 Token · " + h.totals.reduce(0,+).formatted())
                    .font(.system(size:10)).foregroundStyle(.secondary)
            } else { Text(v == .agy ? "Antigravity 暂无可用的账户 Token 总数" : "本机暂无可统计的 Token 记录").font(.system(size:10)).foregroundStyle(.secondary) }
        }.padding(.leading,31).padding(.trailing,2)
    }
    var tokenSummary: some View {
        let valid = Vendor.allCases.compactMap { m.period($0) }
        let forToday = valid.filter { Calendar.current.isDateInToday($0.1.day) }
        let day = forToday.isEmpty ? nil : forToday.reduce(0) { $0 + $1.0.today }
        let month = valid.isEmpty ? nil : valid.reduce(0) { $0 + $1.0.month }
        let partial = valid.count < Vendor.allCases.count || forToday.count < valid.count || valid.contains { $0.1.partial }
        return Button {
            withAnimation(reduceMotion ? nil : .smooth(duration:0.22)) { showTokens.toggle() }
        } label: {
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:3) {
                    HStack(spacing:6) {
                        Text("Token").font(.system(size:11,weight:.semibold))
                        Image(systemName:showTokens ? "chevron.up" : "chevron.down").font(.system(size:8,weight:.semibold)).foregroundStyle(.secondary)
                    }
                    Text(m.demo ? "示例汇总" : (valid.isEmpty ? "未采集" : (partial ? "本机 · 部分统计" : "本机已记录")))
                        .font(.system(size:9)).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                tokenMetric("今日", day)
                tokenMetric("本月", month)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(showTokens ? "收起模型明细" : "展开各家及各模型明细")
    }
    func tokenMetric(_ label: String, _ number: Int?) -> some View {
        VStack(alignment:.trailing,spacing:3) {
            Text(label).font(.system(size:9)).foregroundStyle(.secondary)
            Text(number?.formatted() ?? "—").font(.system(size:12,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }.frame(width:110,alignment:.trailing)
    }
    var tokenDetails: some View {
        let rows = Vendor.allCases.reduce(0) { $0 + (m.period($1)?.0.byModel.count ?? 0) + 1 }
        return Group {
            if rows <= 10 {
                tokenTable
            } else {
                ScrollView { tokenTable }.scrollBounceBehavior(.basedOnSize).frame(height:205)
            }
        }.background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
    }
    var tokenTable: some View {
        VStack(alignment:.leading,spacing:8) {
            ForEach(Vendor.allCases) { v in tokenGroup(v) }
        }.padding(.vertical,8).padding(.leading,8).padding(.trailing,5)
    }
    func tokenGroup(_ v: Vendor) -> some View {
        let pair = m.period(v)
        let today = pair.map { Calendar.current.isDateInToday($0.1.day) } ?? false
        let entries = (pair?.0.byModel ?? [:]).sorted {
            $0.value.month == $1.value.month ? $0.key < $1.key : $0.value.month > $1.value.month
        }
        return VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(v.title).font(.system(size:11,weight:.semibold))
                Spacer()
                if let pair {
                    tokenValues(today ? pair.0.today : nil, pair.0.month)
                } else {
                    Text(v == .agy ? "模型 Token 未采集" : "未采集").font(.system(size:10)).foregroundStyle(.secondary)
                }
            }
            ForEach(entries,id:\.key) { entry in
                HStack(spacing:5) {
                    Text(modelTitle(entry.key)).lineLimit(1).help(entry.key).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    tokenValues(today ? entry.value.today : nil, entry.value.month)
                }.font(.system(size:10)).padding(.leading,8)
            }
        }
    }
    func tokenValues(_ day: Int?, _ month: Int) -> some View {
        HStack(spacing:10) {
            Text(day?.formatted() ?? "—").frame(width:104,alignment:.trailing)
            Text(month.formatted()).frame(width:110,alignment:.trailing)
        }.font(.system(size:10)).monospacedDigit().foregroundStyle(.secondary)
    }
    var footer: some View {
        HStack(spacing:10) {
            Text(m.demo ? "预览模式" : m.checked.map { "检查于 " + $0.formatted(date:.omitted,time:.shortened) } ?? "本地快照")
                .font(.system(size:10)).foregroundStyle(.secondary)
            Spacer()
            Button(m.demo ? "退出预览" : "预览") { m.demo.toggle(); if !m.demo { m.refresh() } }
            Button(guide ? "收起" : "数据来源") {
                withAnimation(reduceMotion ? nil : .smooth(duration:0.2)) { guide.toggle() }
            }
            Button { NSApplication.shared.terminate(nil) } label: { Image(systemName:"power").accessibilityLabel("退出应用") }.help("退出应用")
        }.font(.system(size:10,weight:.medium)).buttonStyle(.plain)
    }
    var instructions: some View {
        VStack(alignment:.leading,spacing:5) {
            Text("额度来自各工具，不等于网页端所有限额。Token 仅统计本机可读日志。")
            Text("Codex 使用已登录的官方 CLI；Claude 使用可选状态栏快照。")
            Text("Gemini 读取 Antigravity 的 Gemini Models 配额池。")
        }.font(.system(size:10)).foregroundStyle(.secondary)
    }
}
struct QuotaApp: App {
    @StateObject private var meter = Meter()
    var body: some Scene {
        MenuBarExtra {
            Panel(m:meter)
        } label: {
            Image(nsImage: KotaAssets.meter).accessibilityLabel("Kota · AI 用量")
        }.menuBarExtraStyle(.window)
    }
}



@MainActor
enum KotaAssets {
    static func read(_ name: String) -> NSImage? {
        Bundle.main.url(forResource:name, withExtension:"png").flatMap { NSImage(contentsOf:$0) }
    }
    static let meter: NSImage = {
        let image = read("KotaMeter") ?? NSImage(systemSymbolName:"line.2.horizontal", accessibilityDescription:nil)!
        image.size = NSSize(width:18,height:18)
        image.isTemplate = true
        return image
    }()
}
struct ProviderMark: View {
    let vendor: Vendor
    var body: some View {
        Text(String(vendor.title.prefix(1)))
            .font(.system(size:10,weight:.semibold,design:.rounded))
            .foregroundStyle(.primary.opacity(0.76))
            .frame(width:18,height:18)
            .background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:5))
    }
}
