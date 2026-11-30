import Foundation
import SafariServices
import SwiftUI
import UIKit

/// Account login for WorkBuddy (CodeBuddy China plan).
///
/// Flow (verified against the live server, see [T-workbuddy-state]):
///   1. POST /v2/plugin/auth/state?platform=workbuddy → {state, authUrl}
///   2. authUrl is ready-made: https://www.codebuddy.cn/login?platform=workbuddy&state=<state>
///   3. The user opens it in ANY browser (in-app, Safari, another device)
///      and signs in — SMS code etc.
///   4. We poll GET /v2/plugin/auth/token?state=<state> every 2 s until
///      code 0 (11217 = "login ing..." while pending), then store tokens.
///   5. refresh via POST /v2/plugin/auth/token/refresh with X-Refresh-Token
///      and X-Auth-Refresh-Source headers.
///
/// [T-workbuddy-any-browser] The link is surfaced in a sheet with a copy
/// button so the login can finish on another device. The old inline
/// ASWebAuthenticationSession flow had a fatal bug: it generated a local
/// `loginSessionId` and appended it to the authUrl with a bare "&", so the
/// server never knew the session and the poll never returned code 0 — the
/// browser said login-successful while the app saw nothing.
@MainActor
final class WorkBuddyOAuthManager: NSObject, ObservableObject {
    static let shared = WorkBuddyOAuthManager()
    private override init() { super.init() }

    private let apiHost = "https://www.workbuddy.cn"

    // MARK: - Status

    func isAuthenticated(instanceId: String) -> Bool {
        ProviderKeychainHelper.loadOAuthToken(
            instanceId: instanceId, as: WorkBuddyTokenStorage.self)?.accessToken != nil
    }

    func maskedToken(instanceId: String) -> String? {
        guard let t = ProviderKeychainHelper.loadOAuthToken(
            instanceId: instanceId, as: WorkBuddyTokenStorage.self)?.accessToken,
              t.count > 8 else { return nil }
        return "\(t.prefix(4))…\(t.suffix(4))"
    }

    func logout(instanceId: String) {
        ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId)
    }

    /// Consumed by the OpenAI-family provider on every request.
    func validAccessToken(instanceId: String) async throws -> String {
        guard var storage = ProviderKeychainHelper.loadOAuthToken(
            instanceId: instanceId, as: WorkBuddyTokenStorage.self) else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 未登录")
        }
        if storage.isExpired, let refresh = storage.refreshToken {
            storage = try await refreshToken(refresh, instanceId: instanceId)
        }
        return storage.accessToken
    }

    // MARK: - Login

    struct LoginSession: Identifiable {
        let id = UUID()
        let url: URL
        let state: String
    }

    enum PollOutcome {
        case pending
        case success(WorkBuddyTokenStorage)
        case failed(String)
    }

    /// Step 1: create the plugin login session and build the link to open.
    ///
    /// [T-workbuddy-state] Verified against the live server (account-switcher
    /// wbauthstate/wbtoken probes, 2026-11-30): auth/state returns BOTH the
    /// `state` AND the ready-made `authUrl`, which already carries
    /// `?platform=workbuddy&state=<the same state>`. The polling endpoint is
    /// `auth/token?state=<state>` — the OLD code generated a local
    /// `loginSessionId` and appended it with a bare "&" instead, so the server
    /// never knew the session and the poll never returned code 0. That is why
    /// the browser said login-successful while the app saw nothing.
    func beginLogin() async throws -> LoginSession {
        let (authUrl, state) = try await requestAuthURL()
        // Rewrite the server's authUrl into the workbuddy.cn format the user
        // already knows from account-switcher (platform + state + version +
        // loginSessionId). The state is the server's own session key — polling
        // auth/token?state=<state> works with whichever page (this one or the
        // account-switcher's) signs it in, because both pages share one login
        // session store keyed by state.
        let formatted = Self.workBuddyLoginURL(state: state) ?? URL(string: authUrl)
        guard let url = formatted else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 登录链接无效")
        }
        return LoginSession(url: url, state: state)
    }

    /// The account-switcher link format: same state, the workbuddy.cn page,
    /// version and a local loginSessionId (cosmetic to the server — the poll
    /// keys off state alone — but the page expects the parameter to exist).
    static func workBuddyLoginURL(state: String) -> URL? {
        var comps = URLComponents(string: "https://www.workbuddy.cn/login")!
        comps.queryItems = [
            URLQueryItem(name: "platform", value: "workbuddy"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "version", value: "2.0.0"),
            URLQueryItem(name: "loginSessionId", value: Self.localLoginSessionId()),
        ]
        return comps.url
    }

    /// 32-char lowercase hex, matching the desktop client's loginSessionId.
    static func localLoginSessionId() -> String {
        let hex = "0123456789abcdef"
        var s = ""
        for _ in 0..<32 { s.append(hex.randomElement() ?? "0") }
        return s
    }

    /// Step 2 (one cycle): ask the server whether the login finished.
    func pollOnce(state: String) async throws -> PollOutcome {
        let (code, msg, data) = try await poll(state: state)
        if code == 0, let d = data {
            let storage = WorkBuddyTokenStorage(
                accessToken: d["accessToken"] as? String ?? "",
                refreshToken: d["refreshToken"] as? String,
                expireDate: Self.date(fromExpiresIn: d["expiresIn"]),
                refreshExpireDate: Self.date(fromExpiresIn: d["refreshExpiresIn"])
            )
            // code 0 without a token: treat as still-in-progress rather than
            // aborting — the server occasionally acks before payload lands.
            if storage.accessToken.isEmpty { return .pending }
            return .success(storage)
        }
        if code == 11217 || code == 0 { return .pending } // login ing...
        return .failed(msg ?? "WorkBuddy: 登录失败（code \(code)）")
    }

    /// Step 3: persist the tokens.
    func saveLogin(_ storage: WorkBuddyTokenStorage, instanceId: String) {
        ProviderKeychainHelper.saveOAuthToken(storage, instanceId: instanceId)
    }

    private func requestAuthURL() async throws -> (String, String) {
        var req = URLRequest(url: URL(string: apiHost + "/v2/plugin/auth/state?platform=workbuddy")!)
        req.httpMethod = "POST"
        req.setValue("1", forHTTPHeaderField: "X-No-Authorization")
        req.setValue("1", forHTTPHeaderField: "X-No-Enterprise-Id")
        req.setValue("1", forHTTPHeaderField: "X-No-Department-Info")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [String: String]())
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any],
              let authUrl = d["authUrl"] as? String,
              let state = d["state"] as? String else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 登录会话申请失败")
        }
        return (authUrl, state)
    }

    private func poll(state: String) async throws -> (code: Int, msg: String?, data: [String: Any]?) {
        let url = URL(string: "\(apiHost)/v2/plugin/auth/token?state=\(state)")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return (json["code"] as? Int ?? -1, json["msg"] as? String, json["data"] as? [String: Any])
    }

    // MARK: - Refresh

    private func refreshToken(_ token: String, instanceId: String) async throws -> WorkBuddyTokenStorage {
        var req = URLRequest(url: URL(string: apiHost + "/v2/plugin/auth/token/refresh")!)
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "X-Refresh-Token")
        req.setValue("minis", forHTTPHeaderField: "X-Auth-Refresh-Source")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [String: String]())
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        guard let d = json["data"] as? [String: Any],
              let access = d["accessToken"] as? String else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 刷新失败")
        }
        let storage = WorkBuddyTokenStorage(
            accessToken: access,
            refreshToken: d["refreshToken"] as? String ?? token,
            expireDate: Self.date(fromExpiresIn: d["expiresIn"]),
            refreshExpireDate: Self.date(fromExpiresIn: d["refreshExpiresIn"])
        )
        ProviderKeychainHelper.saveOAuthToken(storage, instanceId: instanceId)
        return storage
    }

    private static func date(fromExpiresIn value: Any?) -> Date? {
        guard let n = value as? NSNumber else { return nil }
        return Date().addingTimeInterval(n.doubleValue)
    }
}

/// [T-workbuddy-any-browser] Login sheet: shows the login link, offers copy
/// (any browser / another device) and open-in-Safari, then polls until the
/// login lands. Success returns through `onResult(true)`, which
/// AddProviderView turns into the signed-in state + model selection — the
/// same shape as KimiDeviceLoginSheet / CopilotDeviceLoginSheet.
struct WorkBuddyLoginSheet: View {
    let instanceId: String
    var onResult: (Bool) -> Void

    @State private var session: WorkBuddyOAuthManager.LoginSession?
    @State private var statusText = "正在生成登录链接…"
    @State private var failure: String?
    @State private var copied = false
    @State private var showInAppBrowser = false
    @State private var showPasteAlert = false
    @State private var pastedLink = ""
    @State private var pollTask: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 16) {
                if let s = session {
                    Text("登录 WorkBuddy / CodeBuddy")
                        .font(.headline)
                    Text("1. 点「在 Minis 内打开登录页」，在弹出的页面完成手机号验证码登录")
                        .font(.subheadline)
                    Text("2. 登录成功后自动回到这里，进入下一步")
                        .font(.subheadline)
                    Text("（也可以复制链接到电脑或其他手机完成登录，效果相同）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Text(s.url.absoluteString)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.systemFill), in: RoundedRectangle(cornerRadius: 8))

                    Button {
                        UIPasteboard.general.string = s.url.absoluteString
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制登录链接",
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        showPasteAlert = true
                    } label: {
                        Label("粘贴登录链接登录（同切换 App）", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        showInAppBrowser = true
                    } label: {
                        Label("在 Minis 内打开登录页", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    if let failure {
                        Text(failure)
                            .font(.footnote)
                            .foregroundColor(.red)
                        Button("重试") { if let s = session { startPolling(state: s.state) } }
                            .buttonStyle(.borderedProminent)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(statusText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let failure {
                    Text(failure)
                        .font(.footnote)
                        .foregroundColor(.red)
                    Button("重试") { begin() }
                        .buttonStyle(.borderedProminent)
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(statusText)
                    }
                }
                Spacer()
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .navigationTitle("WorkBuddy 登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        pollTask?.cancel()
                        dismiss()
                        onResult(false)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showInAppBrowser) {
            // In-app browser keeps the user inside Minis; the poll above is
            // server-side (state), so it works whichever browser finishes
            // the sign-in. The sheet's own Done closes only the browser.
            if let s = session {
                WorkBuddyInAppBrowser(url: s.url)
            }
        }
        .alert("粘贴登录链接", isPresented: $showPasteAlert) {
            TextField("https://www.workbuddy.cn/login?…", text: $pastedLink)
                .autocapitalization(.none)
                .autocorrectionDisabled()
            Button("打开并等待登录") {
                openPastedLink(pastedLink)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("把 WorkBuddy 登录页给出的那条登录链接整段粘进来（带 state / loginSessionId 的那种）。页面登录完成后点右上角「完成」回到这里。")
        }
        .onAppear(perform: begin)
        .onDisappear { pollTask?.cancel() }
    }

    private func begin() {
        failure = nil
        copied = false
        statusText = "正在生成登录链接…"
        Task {
            do {
                let s = try await WorkBuddyOAuthManager.shared.beginLogin()
                session = s
                statusText = "等待登录完成…"
                startPolling(state: s.state)
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    /// The account-switcher paste route: the user pastes a login link the
    /// WorkBuddy web page offered (state / loginSessionId format), we open it
    /// in the in-app browser and keep polling. The poll keys off the state
    /// parameter of the pasted link — same server-side session the page signs.
    private func openPastedLink(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var work = trimmed
        if !work.lowercased().hasPrefix("http://") && !work.lowercased().hasPrefix("https://") {
            work = "https://" + work
        }
        guard let url = URL(string: work), let host = url.host, !host.isEmpty else {
            failure = "这段内容不是可用的链接"
            return
        }
        // Extract state (falls back to loginSessionId when the page's link
        // carries only that) so polling watches the same session the page
        // will sign in on.
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = comps?.queryItems ?? []
        let state = query.first { $0.name == "state" }?.value
            ?? query.first { $0.name == "loginSessionId" }?.value
        guard let state, !state.isEmpty else {
            failure = "链接里没有 state / loginSessionId，无法关联登录会话"
            return
        }
        pastedLink = ""
        session = WorkBuddyOAuthManager.LoginSession(url: url, state: state)
        statusText = "等待登录完成…"
        showInAppBrowser = true
        startPolling(state: state)
    }

    private func startPolling(state: String) {
        failure = nil
        pollTask?.cancel()
        pollTask = Task {
            let deadline = Date().addingTimeInterval(300) // 5 minutes, as before
            var consecutiveErrors = 0
            while Date() < deadline && !Task.isCancelled {
                do {
                    let outcome = try await WorkBuddyOAuthManager.shared.pollOnce(state: state)
                    consecutiveErrors = 0
                    switch outcome {
                    case .pending:
                        statusText = "等待登录完成…（在弹出的页面完成登录即可）"
                    case .success(let storage):
                        WorkBuddyOAuthManager.shared.saveLogin(storage, instanceId: instanceId)
                        dismiss()
                        onResult(true)
                        return
                    case .failed(let msg):
                        failure = msg
                        return
                    }
                } catch {
                    // Transient network error — keep polling instead of
                    // aborting the whole login (the old flow threw here and
                    // left the user stuck in the browser).
                    consecutiveErrors += 1
                    statusText = "网络波动，继续等待…"
                    if consecutiveErrors >= 15 {
                        failure = "网络异常，多次轮询失败，请重试"
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            if !Task.isCancelled && failure == nil {
                failure = "登录超时（5 分钟），请重试"
            }
        }
    }
}

/// In-app browser for the WorkBuddy login page. Keeps the user inside Minis
/// (matching the original ASWebAuthenticationSession behaviour) while the
/// sheet behind keeps polling the server-side state.
struct WorkBuddyInAppBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.preferredBarTintColor = .systemBackground
        return vc
    }

    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}
