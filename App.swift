import SwiftUI
import AppKit
import Charts

@MainActor
final class Meter: ObservableObject {
    @Published var state: QuotaState
    @Published var busy = false
    #if KOTA_SCREENSHOT
    var demo = false
    var demoAccounts = false
    #else
    let demo = false
    #endif
    @Published var notes: [Vendor:String] = [:]
    let extras = ExtraAccounts()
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
        #if KOTA_SCREENSHOT
        if demo {
            if demoAccounts && v == .claude { return nil }
            let now = Date()
            let sample: [Vendor:(Double, Double, Double, Double)] = [
                .codex:(28,55,7600,153000), .claude:(84,67,4300,250000), .agy:(38,23,10500,391000)
            ]
            if let (a,b,c,d) = sample[v] {
                return Reading(time:now, short:Band(a,now.addingTimeInterval(c)),
                               week:Band(b,now.addingTimeInterval(d)), scope:nil)
            }
        }
        #endif
        return state.quota[v]
    }
    func history(_ v: Vendor) -> History? {
        #if KOTA_SCREENSHOT
        if demo {
            guard v == .codex else { return nil }
            let now = Date(), calendar = Calendar.current
            let day = calendar.startOfDay(for:now)
            let month = calendar.dateInterval(of:.month,for:now)!.start
            let n = 128_420
            let models = ["gpt-astra":ModelUsage(today:42_806,month:513_680),
                          "gpt-sol":ModelUsage(today:85_614,month:898_940)]
            return History(day:day, totals:[n/4,n/3,n/8,n*2/3,n/2,n*4/5,n], partial:false,
                           period:TokenPeriod(monthStart:month,byModel:models))
        }
        #endif
        return state.tokens[v]
    }
    func period(_ v: Vendor) -> (TokenPeriod, History)? {
        guard let h = history(v), let p = h.period, let month = Calendar.current.dateInterval(of:.month,for:Date())?.start,
              month == p.monthStart else { return nil }
        return (p,h)
    }
}

enum AccountChoice: String, CaseIterable, Identifiable {
    case codex, claude, agy, go, deepseek
    var id: Self { self }
    var cli: Vendor? { Vendor(rawValue:rawValue) }
    var api: ExtraProvider? { ExtraProvider(rawValue:rawValue) }
    var title: String {
        switch self {
        case .codex: "ChatGPT / Codex"
        case .claude: "Claude Code"
        case .agy: "Gemini / Antigravity"
        case .go: "OpenCode Go"
        case .deepseek: "DeepSeek API"
        }
    }
    static func pending(cli:Set<Vendor>,api:Set<ExtraProvider>) -> [Self] {
        allCases.filter { choice in
            if let v = choice.cli { return !cli.contains(v) }
            if let p = choice.api { return !api.contains(p) }
            return false
        }
    }
    static func forCLI(_ v: Vendor) -> Self {
        switch v { case .codex: .codex; case .claude: .claude; case .agy: .agy }
    }
}
struct Panel: View {
    @ObservedObject var m: Meter
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage("Kota.language") private var storedLanguage = Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh-Hans" : "en"
    private let previewLanguage: String?
    private var chinese: Bool { (previewLanguage ?? storedLanguage) == "zh-Hans" }
    private var locale: Locale { Locale(identifier:chinese ? "zh_Hans" : "en") }
    private func l(_ zh: String,_ en: String) -> String { chinese ? zh : en }
    @State var detail: Vendor?
    @State private var extraDetail: ExtraProvider?
    @State var guide = false
    @State private var showConnections = false
    @State private var selectedAccount: AccountChoice?
    @State private var copiedStatusLine = false
    @ObservedObject private var extraAccounts: ExtraAccounts
    @State var showTokens: Bool
    init(m: Meter, initialTokens: Bool = false, previewLanguage: String? = nil, initialConnections: Bool = false, initialExtraDetail: ExtraProvider? = nil) {
        self.m = m
        self.extraAccounts = m.extras
        self.previewLanguage = previewLanguage
        _showTokens = State(initialValue:initialTokens)
        _showConnections = State(initialValue:initialConnections)
        _extraDetail = State(initialValue:initialExtraDetail)
    }
    let col: CGFloat = 124
    let account: CGFloat = 148
    let spacing: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            connectedAccounts
            Divider().opacity(0.56)
            tokenSummary.padding(.vertical,9)
            if showTokens { tokenDetails.padding(.bottom,9) }
            Divider().opacity(0.56)
            footer.padding(.top,10)
            if guide { instructions.padding(.top,9) }
            if showConnections { connectionPane.padding(.top,9) }
        }
        // MenuBarExtra owns the only material and corner radius.
        // A nested glass shape would paint a second, differently rounded edge.
        .frame(width:account + col*2 + spacing*2,alignment:.leading)
        .padding(.horizontal, 17)
        .padding(.vertical, 15)
        .environment(\.locale,locale)
        .fixedSize(horizontal:true,vertical:true)
        .onAppear { refreshAccounts(force:false) }
    }
    private var cliConnected: [Vendor] {
        Vendor.allCases.filter { v in
            guard let reading = m.reading(v) else { return false }
            return reading.short != nil || reading.week != nil
        }
    }
    private var apiConnected: [ExtraProvider] {
        ExtraProvider.allCases.filter { extraAccounts.connected.contains($0) }
    }
    private var addOptions: [AccountChoice] {
        AccountChoice.pending(cli:Set(cliConnected),api:Set(apiConnected))
    }
    private func refreshAccounts(force: Bool) {
        m.refresh(force:force)
        guard !m.demo else { return }
        Task { await extraAccounts.refreshIfDue(force:force) }
    }
    var connectedAccounts: some View {
        VStack(alignment:.leading,spacing:0) {
            if !cliConnected.isEmpty || apiConnected.contains(.go) {
                HStack(spacing:spacing) {
                    Text(l("已接入","Connected")).frame(width:account,alignment:.leading)
                    Text(l("5 小时","5 hours")).frame(width:col,alignment:.leading)
                    Text(l("每周","Weekly")).frame(width:col,alignment:.leading)
                }.font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
                 .padding(.bottom,8).accessibilityHidden(true)
            } else if !apiConnected.isEmpty {
                Text(l("已接入","Connected")).font(.system(size:10,weight:.medium)).foregroundStyle(.secondary).padding(.bottom,8)
            } else {
                Text(m.busy ? l("正在检查已登录的服务…","Checking signed-in services…") : l("还没有已接入的账号","No connected accounts yet"))
                    .font(.system(size:11)).foregroundStyle(.secondary).padding(.vertical,12)
            }
            ForEach(cliConnected) { v in
                Divider().opacity(0.56)
                row(v).padding(.vertical,11)
                if detail == v { details(v).padding(.bottom,12).transition(.opacity.combined(with:.move(edge:.top))) }
            }
            ForEach(apiConnected) { p in
                Divider().opacity(0.56)
                extraRow(p).padding(.vertical,11)
                if extraDetail == p { extraDetails(p).padding(.bottom,12).transition(.opacity.combined(with:.move(edge:.top))) }
            }
        }
    }
    var connectionPane: some View {
        VStack(alignment:.leading,spacing:8) {
            Text(l("接入账号","Add account")).font(.system(size:11,weight:.semibold))
            if addOptions.isEmpty && selectedAccount == nil {
                Text(l("所有支持的来源均已接入。","All supported sources are connected.")).foregroundStyle(.secondary)
            }
            if !addOptions.isEmpty {
                Grid(alignment:.leading,horizontalSpacing:6,verticalSpacing:5) {
                    ForEach(Array(stride(from:0,to:addOptions.count,by:2)),id:\.self) { i in
                        GridRow {
                            accountButton(addOptions[i])
                            if i + 1 < addOptions.count { accountButton(addOptions[i+1]) }
                            else { Color.clear.frame(height:23).accessibilityHidden(true) }
                        }
                    }
                }
            }
            if let pick = selectedAccount {
                if let p = pick.api {
                    ExtraPanel(accounts:extraAccounts,chinese:chinese,provider:p).id(p)
                } else if let v = pick.cli {
                    cliSetup(v)
                }
            }
        }.font(.system(size:10)).buttonStyle(.plain)
        .frame(maxWidth:account + col*2 + spacing*2,alignment:.leading)
    }
    func accountButton(_ pick: AccountChoice) -> some View {
        Button {
            selectedAccount = pick; copiedStatusLine = false
        } label: {
            HStack {
                Text(pick.title).lineLimit(1)
                Spacer(minLength:2)
                Image(systemName:selectedAccount == pick ? "checkmark" : "plus").font(.system(size:8))
            }.padding(.horizontal,7).frame(maxWidth:.infinity).frame(height:23)
             .background(.primary.opacity(selectedAccount == pick ? 0.12 : 0.05),in:RoundedRectangle(cornerRadius:6))
        }
    }
    func cliSetup(_ v: Vendor) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(AccountChoice.forCLI(v).title).font(.system(size:11,weight:.semibold))
            if cliConnected.contains(v) {
                Text(l("已接入","Connected")).foregroundStyle(.secondary)
            } else {
                switch v {
                case .codex:
                    Text(l("在终端运行 codex login，用 ChatGPT 账号登录，然后点「检查接入」。","Run codex login, sign in with ChatGPT, then choose Check connection."))
                case .agy:
                    Text(l("在终端启动 agy 并用 Google 账号登录，然后点「检查接入」。","Run agy and sign in with Google, then choose Check connection."))
                case .claude:
                    Text(l("Claude Code 通过状态栏回传额度。把配置合并进 Claude Code 用户设置，正常使用一次 Claude 后再检查；已有状态栏请先看官方说明。","Claude Code supplies quota through its status line. Merge the setup into your user settings, use Claude Code once, and then check. If you already have a custom status line, see the guide first."))
                }
                HStack(spacing:12) {
                    Button(m.busy ? l("检查中…","Checking…") : l("检查接入","Check connection")) { refreshAccounts(force:true) }.disabled(m.busy)
                    if v == .claude {
                        Button(copiedStatusLine ? l("已复制","Copied") : l("复制配置","Copy setup")) { copyClaudeSetup() }
                        Link(l("官方说明","Official guide"),destination:URL(string:"https://code.claude.com/docs/en/statusline")!)
                    }
                }.fontWeight(.medium)
                if let note = m.notes[v] { Text(nonUI(note)).foregroundStyle(.secondary) }
            }
        }.fixedSize(horizontal:false,vertical:true)
    }
    private func copyClaudeSetup() {
        let path = Bundle.main.executablePath ?? "/Applications/Kota.app/Contents/MacOS/Kota"
        let command = "'" + path.replacingOccurrences(of:"'",with:"'\\''") + "' --capture-claude-statusline"
        let data = try? JSONSerialization.data(withJSONObject:["statusLine":["type":"command","command":command]],options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
        if let data,let json = String(data:data,encoding:.utf8) {
            NSPasteboard.general.clearContents()
            copiedStatusLine = NSPasteboard.general.setString(json,forType:.string)
        }
    }
    var header: some View {
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:3) {
                Text("Kota").font(.system(size:19,weight:.semibold))
                Text(m.demo ? l("示例数据 · 不代表账户","Sample data · not your account") : l("订阅余量 · 本机 Token","Subscription quotas · local tokens"))
                    .font(.system(size:10)).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            if m.busy { ProgressView().controlSize(.small).scaleEffect(0.72).accessibilityLabel(l("正在刷新","Refreshing")) }
            Button { refreshAccounts(force:true) } label: {
                Image(systemName:"arrow.clockwise").frame(width:29,height:27)
            }.buttonStyle(.plain).background(.primary.opacity(0.06),in:Capsule())
             .disabled(m.busy || m.demo).accessibilityLabel(l("刷新用量","Refresh usage")).help(l("刷新用量","Refresh usage"))
        }.padding(.bottom,17)
    }
    func row(_ v: Vendor) -> some View {
        let q = m.reading(v)
        return HStack(spacing:spacing) {
            accountLabel(v.title,v.source,expanded:detail == v) {
                ProviderMark(vendor:v)
            } action: {
                withAnimation(reduceMotion ? nil : .smooth(duration:0.22)) {
                    extraDetail = nil
                    detail = detail == v ? nil : v
                }
            }
            quota(q?.short, q?.time, name:l("5 小时","5 hours"))
            quota(q?.week, q?.time, name:l("每周","Weekly"))
        }.frame(minHeight:30)
    }
    func accountLabel<Icon:View>(_ title:String,_ subtitle:String,expanded:Bool,
                                 @ViewBuilder mark:() -> Icon,action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:7) {
                mark().frame(width:24,height:26).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:3) {
                    HStack(spacing:4) {
                        Text(title).font(.system(size:12,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.92)
                        Image(systemName:expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size:7,weight:.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    Text(subtitle).font(.system(size:9)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength:0)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).frame(width:account,alignment:.leading)
         .help(l(title + " 详情",title + " details"))
    }
    private func extraRow(_ p:ExtraProvider) -> some View {
        let entry = extraAccounts.readings[p]
        return HStack(spacing:spacing) {
            accountLabel(p.title,p == .go ? l("订阅 · 含月额度","Monthly available") : l("按量计费","Pay as you go"),expanded:extraDetail == p) {
                ExtraProviderMark(provider:p)
            } action: {
                withAnimation(reduceMotion ? nil : .smooth(duration:0.22)) {
                    detail = nil
                    extraDetail = extraDetail == p ? nil : p
                }
            }
            if p == .go {
                if let entry, case let .go(q) = entry.0 {
                    quota(q.rolling,entry.1,name:l("5 小时","5 hours"))
                    quota(q.weekly,entry.1,name:l("每周","Weekly"))
                } else {
                    quota(nil,nil,name:l("5 小时","5 hours"))
                    quota(nil,nil,name:l("每周","Weekly"))
                }
            } else {
                balanceSummary(entry)
            }
        }.frame(minHeight:30)
    }
    private func balanceSummary(_ entry:(ExtraReading,Date)?) -> some View {
        let amounts: [Funds] = if let entry, case let .funds(_, items) = entry.0 { items } else { [] }
        let stale = entry.map { Date().timeIntervalSince($0.1) > 900 } ?? false
        return VStack(alignment:.leading,spacing:4) {
            HStack(spacing:8) {
                Text(l("API 可用余额","Available API balance")).font(.system(size:10)).foregroundStyle(.secondary)
                Spacer(minLength:4)
                Text(amounts.first.map { currency($0.total,$0.currency) } ?? "—")
                    .font(.system(size:11,weight:.medium,design:.monospaced)).lineLimit(1)
            }
            if amounts.count > 1 || stale {
                HStack(spacing:4) {
                    if stale { Text(l("旧数据","Stale")) }
                    Spacer()
                    if let second = amounts.dropFirst().first { Text(currency(second.total,second.currency)).monospacedDigit() }
                }.font(.system(size:9)).foregroundStyle(.secondary)
            }
        }.frame(width:2*col+spacing)
         .accessibilityElement(children:.combine)
    }
    private func extraDetails(_ p:ExtraProvider) -> some View {
        VStack(alignment:.leading,spacing:7) {
            if let (reading,time) = extraAccounts.readings[p] {
                switch reading {
                case let .go(q):
                    HStack(spacing:spacing) {
                        Text(l("账单月额度","Billing month")).font(.system(size:10,weight:.medium))
                            .frame(width:account-31,alignment:.leading)
                        quota(q.monthly,time,name:l("账单月","Billing month"))
                        Spacer(minLength:0)
                    }
                case let .funds(available,amounts):
                    ForEach(amounts) { b in
                        Text(l("赠送","Granted") + " " + currency(b.grant,b.currency) + "  ·  " + l("充值","Paid") + " " + currency(b.toppedUp,b.currency))
                            .font(.system(size:10)).foregroundStyle(.secondary)
                    }
                    if !available { Text(l("当前余额不足以调用 API","Current balance is insufficient for API calls")).font(.system(size:10)).foregroundStyle(.orange) }
                }
                Text(l("查询于 ","Checked ") + time.formatted(.dateTime.hour().minute().locale(locale)))
                    .font(.system(size:9)).foregroundStyle(.secondary)
            }
            if let issue = extraAccounts.issues[p] {
                Text(extraIssueMessage(issue,chinese:chinese)).font(.system(size:10)).foregroundStyle(.orange)
            }
            Button(l("管理账号","Manage account")) {
                selectedAccount = p == .go ? .go : .deepseek
                copiedStatusLine = false
                showConnections = true
            }.font(.system(size:10,weight:.medium)).buttonStyle(.plain)
        }.padding(.leading,31).padding(.trailing,2)
    }
    private func currency(_ value:Decimal,_ code:String) -> String {
        code + " " + value.formatted(.number.precision(.fractionLength(2)).locale(locale))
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
            Text(expired ? l("已到重置时间","Reset due") : (band?.reset.map(resetLabel) ?? (band == nil ? l("未提供","Unavailable") : l("重置时间未提供","Reset time unavailable"))) + (stale ? l(" · 旧"," · stale") : ""))
                .lineLimit(1).font(.system(size:9)).foregroundStyle(.secondary)
        }.frame(width:col)
         .accessibilityElement(children:.ignore)
         .accessibilityLabel(l("\(name)剩余额度","\(name) remaining quota"))
         .accessibilityValue(value.map { "\(Int($0.rounded()))%" + (stale ? l("，旧数据",", stale data") : "") } ?? l("未提供","Unavailable"))
         .help(band?.reset?.formatted(.dateTime.year().month(.wide).day().hour().minute().locale(locale)) ?? l("重置时间未提供","Reset time unavailable"))
    }
    func resetLabel(_ reset: Date) -> String {
        if Calendar.current.isDateInToday(reset) { return l("今天 ","Today ") + reset.formatted(.dateTime.hour().minute().locale(locale)) }
        return reset.formatted(.dateTime.month(.defaultDigits).day().hour().minute().locale(locale))
    }
    func details(_ v: Vendor) -> some View {
        let h = m.history(v)
        let q = m.reading(v)
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(nonUI(q?.scope ?? v.source)).font(.system(size:11,weight:.semibold)).lineLimit(1)
                Spacer()
                if let q { Text(l("额度快照 ","Snapshot ") + q.time.formatted(.dateTime.month(.defaultDigits).day().hour().minute().locale(locale))).font(.system(size:9)).foregroundStyle(.secondary) }
            }
            if let note = m.notes[v], !m.demo { Text(nonUI(note)).font(.system(size:10)).foregroundStyle(.secondary) }
            if let h, h.totals.count == 7 {
                Chart(Array(h.totals.enumerated()),id:\.offset) { x in
                    BarMark(x:.value(l("日期","Date"),x.offset),y:.value("Token",x.element))
                        .foregroundStyle(Color.accentColor.opacity(x.offset == 6 ? 0.85 : 0.45))
                        .cornerRadius(2)
                }.chartLegend(.hidden).chartXAxis(.hidden).chartYAxis(.hidden).frame(height:35)
                 .accessibilityLabel(l("过去七天本机 Token","Local tokens in the past 7 days"))
                Text((h.partial ? l("部分日志 · ","Partial logs · ") : "") + l("7 日本机 Token · ","7-day local tokens · ") + format(h.totals.reduce(0,+)))
                    .font(.system(size:10)).foregroundStyle(.secondary)
            } else { Text(v == .agy ? l("Antigravity 暂无可用的账户 Token 总数","Antigravity token totals are not collected") : l("本机暂无可统计的 Token 记录","No local token records")).font(.system(size:10)).foregroundStyle(.secondary) }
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
                        Text(l("Token","Tokens")).font(.system(size:11,weight:.semibold))
                        Image(systemName:showTokens ? "chevron.up" : "chevron.down").font(.system(size:8,weight:.semibold)).foregroundStyle(.secondary)
                    }
                    Text(m.demo ? l("示例汇总","Sample totals") : (valid.isEmpty ? l("未采集","Not collected") : (partial ? l("本机 · 部分统计","Local · partial coverage") : l("本机已记录","Recorded locally"))))
                        .font(.system(size:9)).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                tokenMetric(l("今日","Today"), day)
                tokenMetric(l("本月","This month"), month)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(showTokens ? l("收起模型明细","Hide model breakdown") : l("展开各家及各模型明细","Show provider and model breakdown"))
    }
    func tokenMetric(_ label: String, _ number: Int?) -> some View {
        VStack(alignment:.trailing,spacing:3) {
            Text(label).font(.system(size:9)).foregroundStyle(.secondary)
            Text(number.map(format) ?? "—").font(.system(size:12,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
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
                    Text(v == .agy ? l("模型 Token 未采集","Model tokens not collected") : l("未采集","Not collected")).font(.system(size:10)).foregroundStyle(.secondary)
                }
            }
            ForEach(entries,id:\.key) { entry in
                HStack(spacing:5) {
                    Text(entry.key == "未归因" ? l("未归因","Unattributed") : modelTitle(entry.key)).lineLimit(1).help(entry.key).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    tokenValues(today ? entry.value.today : nil, entry.value.month)
                }.font(.system(size:10)).padding(.leading,8)
            }
        }
    }
    func tokenValues(_ day: Int?, _ month: Int) -> some View {
        HStack(spacing:10) {
            Text(day.map(format) ?? "—").frame(width:104,alignment:.trailing)
            Text(format(month)).frame(width:110,alignment:.trailing)
        }.font(.system(size:10)).monospacedDigit().foregroundStyle(.secondary)
    }
    private func format(_ n: Int) -> String { n.formatted(.number.locale(locale)) }
    private func nonUI(_ s: String) -> String {
        guard !chinese else { return s }
        let english = [
            "Codex 订阅额度":"Codex subscription quota",
            "Claude Code 状态栏快照":"Claude Code status-line snapshot",
            "无法创建临时目录":"Could not create a temporary directory",
            "无法读取 CLI 输出":"Could not read CLI output",
            "CLI 输出过大":"CLI output exceeded the size limit",
            "Codex 接口初始化失败":"Could not initialize Codex",
            "Codex 额度不可读，请检查登录":"Could not read Codex quota. Check sign-in.",
            "Codex 未返回可识别的额度":"Codex returned no supported quota",
            "接入 Claude Code 状态栏后更新":"Connect the Claude Code status line to show quotas",
            "agy 未返回可识别的 Gemini 额度":"agy returned no supported Gemini quota"
        ]
        if let message = english[s] { return message }
        for cli in ["codex","agy"] {
            switch s {
            case "未找到 " + cli: return "\(cli) not found"
            case "无法启动 " + cli: return "Could not start \(cli)"
            case cli + " 暂不可读": return "\(cli) is unavailable"
            case cli + " 未返回用量": return "\(cli) did not return usage"
            case cli + " 查询超时": return "\(cli) timed out"
            default: continue
            }
        }
        return s
    }
    var languageChoice: some View {
        HStack(spacing:2) {
            languageButton("中文", id:"zh-Hans")
            languageButton("EN", id:"en")
        }.padding(2).background(.primary.opacity(0.07),in:Capsule())
    }
    func languageButton(_ label: String,id: String) -> some View {
        let selected = (previewLanguage ?? storedLanguage) == id
        return Button {
            storedLanguage = id
        } label: {
            Text(label).font(.system(size:9,weight:selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
                .padding(.horizontal,5).frame(height:18)
                .background(.primary.opacity(selected ? 0.10 : 0),in:Capsule())
        }.accessibilityLabel(id == "en" ? "English" : "简体中文")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    var footer: some View {
        HStack(spacing:10) {
            Text(m.demo ? l("示例数据","Sample data") : m.checked.map { l("检查于 ","Checked ") + $0.formatted(.dateTime.hour().minute().locale(locale)) } ?? l("本地快照","Local snapshot"))
                .font(.system(size:10)).foregroundStyle(.secondary)
            Spacer()
            Button(guide ? l("收起","Hide sources") : l("数据来源","Sources")) {
                withAnimation(reduceMotion ? nil : .smooth(duration:0.2)) { guide.toggle() }
            }
            Button(showConnections ? l("完成","Done") : l("接入账号","Add account")) {
                withAnimation(reduceMotion ? nil : .smooth(duration:0.2)) { showConnections.toggle() }
                selectedAccount = nil; copiedStatusLine = false
            }
            languageChoice
            Button { NSApplication.shared.terminate(nil) } label: { Image(systemName:"power").accessibilityLabel(l("退出应用","Quit Kota")) }.help(l("退出应用","Quit Kota"))
        }.font(.system(size:10,weight:.medium)).buttonStyle(.plain)
    }
    var instructions: some View {
        VStack(alignment:.leading,spacing:5) {
            Text(l("额度来自各工具，不等于网页端所有限额。Token 仅统计本机可读日志。","Quotas are tool-specific, not all web quotas. Tokens are from supported local logs."))
            Text(l("Codex 使用已登录的官方 CLI；Claude 使用可选状态栏快照。","Codex uses its signed-in CLI. Claude uses optional status-line snapshots."))
            Text(l("Gemini 读取 Antigravity 的 Gemini Models 配额池。","Gemini shows the Antigravity Gemini Models pool."))
        }.font(.system(size:10)).foregroundStyle(.secondary)
            .frame(maxWidth:account + col*2 + spacing*2,alignment:.leading)
    }
}
struct QuotaApp: App {
    @StateObject private var meter = Meter()
    var body: some Scene {
        MenuBarExtra {
            Panel(m:meter)
        } label: {
            Image(nsImage: KotaAssets.meter).accessibilityLabel("Kota")
        }.menuBarExtraStyle(.window)
    }
}



@MainActor
enum KotaAssets {
    static func read(_ name: String) -> NSImage? {
        Bundle.main.url(forResource:name, withExtension:"png").flatMap { NSImage(contentsOf:$0) }
    }
    private static func brandMark(_ name: String) -> NSImage? {
        Bundle.main.url(forResource:name, withExtension:"png", subdirectory:"BrandMarks")
            .flatMap { NSImage(contentsOf:$0) }
    }
    static let chatLight = brandMark("ChatGPT-light")
    static let chatDark = brandMark("ChatGPT-dark")
    static let claude = brandMark("Claude-spark")
    static let gemini = brandMark("Gemini-spark")
    static let openCodeLight = brandMark("OpenCode-light")
    static let openCodeDark = brandMark("OpenCode-dark")
    static let deepSeek = brandMark("DeepSeek")
    static let meter: NSImage = {
        let image = read("KotaMeter") ?? NSImage(systemSymbolName:"line.2.horizontal", accessibilityDescription:nil)!
        image.size = NSSize(width:18,height:18)
        image.isTemplate = true
        return image
    }()
}
struct ProviderMark: View {
    @Environment(\.colorScheme) var appearance
    let vendor: Vendor
    var body: some View {
        let brand: NSImage? = switch vendor {
        case .codex: appearance == .dark ? KotaAssets.chatDark : KotaAssets.chatLight
        case .claude: KotaAssets.claude
        case .agy: KotaAssets.gemini
        }
        if let brand {
            Image(nsImage:brand).renderingMode(.original).resizable()
                .aspectRatio(contentMode:.fit).frame(width:18,height:18)
        } else {
            Text(String(vendor.title.prefix(1)))
                .font(.system(size:10,weight:.semibold,design:.rounded))
                .foregroundStyle(.primary.opacity(0.76)).frame(width:18,height:18)
        }
    }
}

struct ExtraProviderMark: View {
    @Environment(\.colorScheme) var appearance
    let provider: ExtraProvider

    var body: some View {
        let mark = provider == .go ? (appearance == .dark ? KotaAssets.openCodeDark : KotaAssets.openCodeLight) : KotaAssets.deepSeek
        if let mark {
            Image(nsImage:mark).renderingMode(.original).resizable().aspectRatio(contentMode:.fit)
                .frame(width:provider == .go ? 16 : 20,height:20)
        } else {
            Text(provider == .go ? "O" : "D").font(.system(size:10,weight:.semibold,design:.rounded))
                .foregroundStyle(.secondary).frame(width:18,height:18)
        }
    }
}
