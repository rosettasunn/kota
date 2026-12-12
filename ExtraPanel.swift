import SwiftUI

@MainActor
final class ExtraAccounts: ObservableObject {
    @Published var readings:[ExtraProvider:(ExtraReading,Date)] = [:]
    @Published var connected:Set<ExtraProvider> = []
    @Published var busy:Set<ExtraProvider> = []
    @Published var issues:[ExtraProvider:ExtraError] = [:]
    private var checkedAt: Date?
    func refreshIfDue(force: Bool) async {
        if !force, let checkedAt, Date().timeIntervalSince(checkedAt) < 300 { return }
        checkedAt = Date()
        async let go: Void = refresh(.go)
        async let ds: Void = refresh(.deepseek)
        _ = await (go,ds)
    }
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
    let provider: ExtraProvider
    @State private var editing = true
    @State private var key = ""
    private func l(_ zh: String,_ en: String) -> String { chinese ? zh : en }
    var body: some View {
        let p = provider
        let linked = accounts.connected.contains(p)
        let busy = accounts.busy.contains(p)
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:10) {
                Text(p.title).font(.system(size:11,weight:.semibold))
                Spacer()
                if busy { ProgressView().controlSize(.small).scaleEffect(0.65).accessibilityLabel(l("正在查询","Checking")) }
                if linked {
                    Button(editing ? l("收起输入","Hide field") : l("换 Key","Change key")) {
                        key = ""; editing.toggle()
                    }.disabled(busy)
                    Button(l("断开","Disconnect")) {
                        accounts.disconnect(p); key = ""; editing = true
                    }.disabled(busy)
                }
            }
            if editing {
                HStack(spacing:8) {
                    SecureField(l("粘贴此服务的 API Key","Paste this provider’s API key"),text:$key)
                        .textFieldStyle(.roundedBorder).disabled(busy)
                    Button(l("验证并保存","Verify and save")) {
                        let value = key.trimmingCharacters(in:.whitespacesAndNewlines)
                        Task {
                            if await accounts.connect(p,key:value) { key = ""; editing = false }
                        }
                    }.disabled(busy || !validExtraKey(key.trimmingCharacters(in:.whitespacesAndNewlines)))
                }
                Text(l("Key 只存于本机钥匙串，只发送给对应官方接口。","The key stays in your Mac Keychain and is sent only to its provider."))
                    .foregroundStyle(.secondary).lineLimit(2)
            } else if linked && !busy {
                Text(l("已接入","Connected")).foregroundStyle(.secondary)
            }
            if let issue = accounts.issues[p] { Text(extraIssueMessage(issue,chinese:chinese)).foregroundStyle(.orange) }
        }.font(.system(size:10)).buttonStyle(.plain)
    }
}

func extraIssueMessage(_ e: ExtraError,chinese:Bool) -> String {
        func l(_ zh:String,_ en:String) -> String { chinese ? zh : en }
        return switch e {
        case .keychain: l("无法访问本机钥匙串","Could not access Keychain")
        case .badKey: l("Key 无效或已过期","Invalid or expired key")
        case .forbidden: l("此 Key 无对应权限或订阅","This key lacks access or a matching subscription")
        case .rateLimited: l("查询过于频繁，稍后再试","Too many checks. Try later.")
        case .malformed: l("无法识别官方接口返回的数据","Unexpected provider response")
        case .unavailable: l("官方接口暂不可用","Provider endpoint unavailable")
        }
    }
