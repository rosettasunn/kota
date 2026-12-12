import SwiftUI

@MainActor
final class ExtraAccounts: ObservableObject {
    @Published var readings:[ExtraProvider:(ExtraReading,Date)] = [:]
    @Published var connected:Set<ExtraProvider> = []
    @Published var busy:Set<ExtraProvider> = []
    @Published var issues:[ExtraProvider:ExtraError] = [:]
    func refresh(_ p: ExtraProvider) async {
        guard busy.insert(p).inserted else { return }
        defer { busy.remove(p) }
        issues[p] = nil
        do {
            guard let key = try ExtraSecrets.load(p) else {
                connected.remove(p); readings[p] = nil; return
            }
            connected.insert(p)
            let r = try await readExtra(p,key:key)
            readings[p] = (r,Date())
        } catch is CancellationError {
            return
        } catch {
            issues[p] = error as? ExtraError ?? .unavailable
        }
    }
    func connect(_ p: ExtraProvider, key: String) async -> Bool {
        guard busy.insert(p).inserted else { return false }
        defer { busy.remove(p) }
        issues[p] = nil
        do {
            let reading = try await readExtra(p,key:key)
            try ExtraSecrets.save(key,p)
            connected.insert(p)
            readings[p] = (reading,Date())
            return true
        } catch is CancellationError {
            return false
        } catch {
            issues[p] = error as? ExtraError ?? .unavailable
            return false
        }
    }
    func disconnect(_ p: ExtraProvider) {
        guard !busy.contains(p) else { return }
        do {
            try ExtraSecrets.remove(p)
            connected.remove(p); readings[p] = nil; issues[p] = nil
        } catch { issues[p] = .keychain }
    }
}

struct ExtraPanel: View {
    @ObservedObject var accounts: ExtraAccounts
    let chinese: Bool
    let locale: Locale
    @State private var editing: ExtraProvider?
    @State private var key = ""
    private func l(_ zh: String,_ en: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            ForEach(ExtraProvider.allCases) { p in
                if p == .deepseek { Divider().opacity(0.55) }
                group(p)
            }
        }.font(.system(size:10)).padding(.vertical,7).padding(.horizontal,7).buttonStyle(.plain)
        .task {
            async let go: Void = accounts.refresh(.go)
            async let ds: Void = accounts.refresh(.deepseek)
            _ = await (go,ds)
        }
    }
    func group(_ p: ExtraProvider) -> some View {
        let linked = accounts.connected.contains(p)
        let busy = accounts.busy.contains(p)
        return VStack(alignment:.leading,spacing:6) {
            HStack(spacing:10) {
                Text(p.title).font(.system(size:11,weight:.semibold))
                Spacer()
                if busy { ProgressView().controlSize(.small).scaleEffect(0.65).accessibilityLabel(l("正在查询","Checking")) }
                if linked && editing != p {
                    Button { Task { await accounts.refresh(p) } } label: { Image(systemName:"arrow.clockwise") }
                        .disabled(busy).help(l("刷新","Refresh")).accessibilityLabel(l("刷新","Refresh"))
                }
                Button(editing == p ? l("取消","Cancel") : linked ? l("换 Key","Change key") : l("连接","Connect")) {
                    key = ""; editing = editing == p ? nil : p
                }.disabled(busy)
                if linked && editing == p {
                    Button(l("断开","Disconnect")) {
                        accounts.disconnect(p); key = ""; editing = nil
                    }.disabled(busy)
                }
            }
            if editing == p {
                HStack(spacing:8) {
                    SecureField(l("粘贴此服务的 API Key","Paste this provider’s API key"),text:$key)
                        .textFieldStyle(.roundedBorder).disabled(busy)
                    Button(l("验证并保存","Verify and save")) {
                        let value = key.trimmingCharacters(in:.whitespacesAndNewlines)
                        Task {
                            if await accounts.connect(p,key:value) { key = ""; editing = nil }
                        }
                    }.disabled(busy || !validExtraKey(key.trimmingCharacters(in:.whitespacesAndNewlines)))
                }
                Text(l("Key 只存于本机钥匙串，只发送给对应官方接口。","The key stays in your Mac Keychain and is sent only to its provider."))
                    .foregroundStyle(.secondary).lineLimit(2)
            }
            if let (reading,time) = accounts.readings[p] {
                switch reading {
                case let .go(q):
                    HStack(alignment:.top,spacing:12) {
                        quota(l("5 小时","5 hours"),q.rolling)
                        quota(l("每周","Weekly"),q.weekly)
                        quota(l("每月","Monthly"),q.monthly)
                    }
                case let .funds(available,entries):
                    if entries.isEmpty { Text(l("未返回余额","No balances returned")).foregroundStyle(.secondary) }
                    ForEach(entries) { b in
                        HStack {
                            Text(l("可用余额","Balance"))
                            Text(money(b.total,b.currency)).font(.system(size:13,weight:.semibold)).monospacedDigit()
                            Spacer(minLength:4)
                            Text(l("赠送","Granted") + " " + money(b.grant,b.currency) + "  ·  " + l("充值","Paid") + " " + money(b.toppedUp,b.currency))
                                .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                        }
                    }
                    if !available { Text(l("当前余额不足以调用 API","Current balance is insufficient for API calls")).foregroundStyle(.orange) }
                }
                Text(l("查询于 ","Checked ") + time.formatted(.dateTime.hour().minute().locale(locale)))
                    .foregroundStyle(.secondary)
            } else if editing != p && !busy && accounts.issues[p] == nil {
                Text(l("未连接","Not connected")).foregroundStyle(.secondary)
            }
            if let issue = accounts.issues[p] { Text(message(issue)).foregroundStyle(.orange) }
        }
    }
    func money(_ x: Decimal,_ currency: String) -> String {
        x.formatted(.currency(code:currency).locale(locale))
    }
    func quota(_ title: String,_ b: Band) -> some View {
        let ended = b.reset.map { $0 <= Date() } ?? false
        return VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(title)
                Spacer()
                Text(ended ? "—" : "\(Int(b.remaining.rounded()))%").monospacedDigit()
            }
            GeometryReader { g in
                ZStack(alignment:.leading) {
                    Capsule().fill(.primary.opacity(0.11))
                    if !ended {
                        Capsule().fill(b.remaining <= 20 ? Color.orange : Color.accentColor)
                            .frame(width:g.size.width * b.remaining / 100)
                    }
                }
            }.frame(height:6)
            if let reset = b.reset {
                Text(ended ? l("待刷新","Refresh to update") : reset.formatted(.dateTime.month(.defaultDigits).day().hour().minute().locale(locale)))
                    .foregroundStyle(.secondary).lineLimit(1)
            }
        }.frame(maxWidth:.infinity)
         .accessibilityElement(children:.combine)
    }
    func message(_ e: ExtraError) -> String {
        switch e {
        case .keychain: l("无法访问本机钥匙串","Could not access Keychain")
        case .badKey: l("Key 无效或已过期","Invalid or expired key")
        case .forbidden: l("此 Key 无对应权限或订阅","This key lacks access or a matching subscription")
        case .rateLimited: l("查询过于频繁，稍后再试","Too many checks. Try later.")
        case .malformed: l("无法识别官方接口返回的数据","Unexpected provider response")
        case .unavailable: l("官方接口暂不可用","Provider endpoint unavailable")
        }
    }
}
