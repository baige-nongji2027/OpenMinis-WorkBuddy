import Foundation
import SafariServices
import WebKit
import SwiftUI
import UIKit

/// Selector target for the login browser's Done button: dismisses whatever
/// presented it. Lives on UIViewController so #selector can find it.
extension UIViewController {
    @objc func dismissSelf() {
        dismiss(animated: true)
    }
}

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
        // [T-workbuddy-login-url] The user-verified login link format is the
        // workbuddy.cn page with version + loginSessionId — the same format
        // Apelin uses (user: "apelin用的就是这个链接，而apelin可以做到显示
        // 桌面客户端"). The identity comes from the request headers, not the
        // page domain (46's domain-swap theory was wrong; 50's WorkBuddy/5.5.6
        // UA is the actual difference).
        guard let comps = URLComponents(string: "https://www.workbuddy.cn/login") else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 登录链接无效")
        }
        var q = comps.queryItems ?? []
        q.append(contentsOf: [
            URLQueryItem(name: "platform", value: "workbuddy"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "version", value: "2.0.0"),
            URLQueryItem(name: "loginSessionId", value: Self.localLoginSessionId()),
        ])
        var out = comps
        out.queryItems = q
        guard let url = out.url else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 登录链接无效")
        }
        return LoginSession(url: url, state: state)
    }

    /// 32-char lowercase hex, matching the desktop client's loginSessionId.
    static func localLoginSessionId() -> String {
        let hex = "0123456789abcdef"
        var s = ""
        for _ in 0..<32 { s.append(hex.randomElement() ?? "0") }
        return s
    }

    // MARK: - Token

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

    /// [T-workbuddy-cli-identity] The headers the Apelin agent engine sends on
    /// the WorkBuddy auth flow (read off apelin-agent's binary): Accept,
    /// X-Requested-With, Origin/Referer (codebuddy.cn) and UA "WorkBuddy/5.5.6"
    /// — the WorkBuddy app's own client UA. The token minted through this
    /// flow carries the usage side "使用端 = WorkBuddy". Without these the
    /// token lands in the unidentified bucket (no usage side shown, prompts
    /// recorded in full). Same flow, the WorkBuddy app's voice.
    private func applyDeviceHeaders(_ req: URLRequest) -> URLRequest {
        var r = req
        r.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        r.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        r.setValue("https://www.codebuddy.cn", forHTTPHeaderField: "Origin")
        r.setValue("https://www.codebuddy.cn/", forHTTPHeaderField: "Referer")
        r.setValue("WorkBuddy/5.5.6", forHTTPHeaderField: "User-Agent")
        return r
    }

    private func requestAuthURL() async throws -> (String, String) {
        var req = URLRequest(url: URL(string: apiHost + "/v2/plugin/auth/state?platform=workbuddy")!)
        req.httpMethod = "POST"
        req.setValue("1", forHTTPHeaderField: "X-No-Authorization")
        req.setValue("1", forHTTPHeaderField: "X-No-Enterprise-Id")
        req.setValue("1", forHTTPHeaderField: "X-No-Department-Info")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [String: String]())
        req = applyDeviceHeaders(req)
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
        var req = URLRequest(url: URL(string: "\(apiHost)/v2/plugin/auth/token?state=\(state)")!)
        req = applyDeviceHeaders(req)
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return (json["code"] as? Int ?? -1, json["msg"] as? String, json["data"] as? [String: Any])
    }

    // MARK: - Refresh

    private func refreshToken(_ token: String, instanceId: String) async throws -> WorkBuddyTokenStorage {
        var req = URLRequest(url: URL(string: apiHost + "/v2/plugin/auth/token/refresh")!)
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "X-Refresh-Token")
        // [T-workbuddy-usage-side] Experimental: the usage-side label may key
        // off this value (Apelin builds it at runtime; no literal in its
        // binary). Round 1: "workbuddy". If the usage export still shows an
        // empty 使用端 after a fresh login + one message, next round tries
        // "desktop" / "plugin".
        req.setValue("workbuddy", forHTTPHeaderField: "X-Auth-Refresh-Source")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [String: String]())
        req = applyDeviceHeaders(req)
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

    // MARK: - Client login (phone + SMS)

    /// [T-workbuddy-client-login] Signing in the way the WorkBuddy client does,
    /// in one SMS, without a browser. Verified against the live service with
    /// the probes in Tests/wbprobe*.m; the chain is:
    ///
    ///   1. POST /v2/plugin/auth/state?platform=workbuddy      → state
    ///   2. GET  /auth-v2/realms/copilot/signin/oneid/login
    ///           ?platform=workbuddy&state=<state>             → session_state
    ///   3. POST /auth-v2/realms/copilot/signin/phone/sms
    ///           {session_state, state, phone}                 → status ok
    ///   4. POST /auth-v2/realms/copilot/signin/phone/verify
    ///           {session_state, state, phone, sms_code}       → ticket
    ///   5. GET  /auth-v2/realms/copilot/signin/finalize
    ///           ?ticket=<ticket>&response_type=token
    ///           &session_state=<session_state>                → access_token
    ///
    /// Step 5 is the one no document mentions: the plugin token endpoint
    /// (/v2/plugin/auth/token?state=) keeps answering 11217 "login ing" after
    /// an SMS login, because auth-v2 signs its own session — the ticket has to
    /// be finalized there. Each auth-v2 GET mints a NEW session_state, so the
    /// value from step 2 must be carried through steps 3-5 unchanged.
    ///
    /// The headers are the plain ones the working implementation sends: no CLI
    /// user-agent, no X-No-Authorization. auth-v2 identifies the attempt by
    /// session_state/ticket alone.

    struct ClientLoginSession {
        let state: String
        let sessionState: String
    }

    private static let authHost = "https://www.workbuddy.cn/auth-v2/realms/copilot"

    /// Step 1 + 2: open a login state and its auth-v2 session.
    func beginClientLogin() async throws -> ClientLoginSession {
        var stateReq = URLRequest(url: URL(string: apiHost + "/v2/plugin/auth/state?platform=workbuddy")!)
        stateReq.httpMethod = "POST"
        stateReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        stateReq.setValue("application/json", forHTTPHeaderField: "Accept")
        stateReq.setValue("WorkBuddy", forHTTPHeaderField: "User-Agent")
        stateReq.httpBody = Data("{}".utf8)
        let (stateData, _) = try await URLSession.shared.data(for: stateReq)
        let stateJSON = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any]
        guard let state = (stateJSON?["data"] as? [String: Any])?["state"] as? String, !state.isEmpty else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy：登录状态申请失败")
        }

        var sessionReq = URLRequest(url: URL(string:
            "\(Self.authHost)/signin/oneid/login?platform=workbuddy&state=\(state)")!)
        sessionReq.setValue("application/json", forHTTPHeaderField: "Accept")
        sessionReq.setValue("https://www.workbuddy.cn", forHTTPHeaderField: "Origin")
        sessionReq.setValue("https://www.workbuddy.cn/login", forHTTPHeaderField: "Referer")
        let (sessionData, _) = try await URLSession.shared.data(for: sessionReq)
        let sessionJSON = try? JSONSerialization.jsonObject(with: sessionData) as? [String: Any]
        guard let sessionState = sessionJSON?["session_state"] as? String, !sessionState.isEmpty else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy：登录会话建立失败")
        }
        return ClientLoginSession(state: state, sessionState: sessionState)
    }

    /// Step 3: ask for the SMS code.
    func sendClientLoginCode(phone: String, session: ClientLoginSession) async throws {
        let body: [String: String] = [
            "session_state": session.sessionState,
            "state": session.state,
            "phone": phone,
        ]
        let json = try await postAuth("/signin/phone/sms", body: body)
        let status = json["status"] as? String ?? "ok"
        guard status == "ok" else {
            let why = (json["error_description"] as? String) ?? (json["error"] as? String) ?? status
            throw LLMError.invalidAPIKey(detail: "WorkBuddy：验证码没有发出去（\(why)）")
        }
    }

    /// Step 4 + 5: redeem the code and finish the sign-in, returning the access
    /// token and its expiry.
    func finishClientLogin(code: String, phone: String, session: ClientLoginSession) async throws -> WorkBuddyTokenStorage {
        let verifyJSON = try await postAuth("/signin/phone/verify", body: [
            "session_state": session.sessionState,
            "state": session.state,
            "phone": phone,
            "sms_code": code,
        ])
        guard let ticket = verifyJSON["ticket"] as? String, !ticket.isEmpty else {
            let why = (verifyJSON["error_description"] as? String)
                ?? (verifyJSON["error"] as? String)
                ?? (verifyJSON["status"] as? String)
                ?? "验证码没有通过"
            throw LLMError.invalidAPIKey(detail: "WorkBuddy：\(why)")
        }

        // Step 5: the finalize call that no document lists.
        var comps = URLComponents(string: "\(Self.authHost)/signin/finalize")!
        comps.queryItems = [
            URLQueryItem(name: "ticket", value: ticket),
            URLQueryItem(name: "response_type", value: "token"),
            URLQueryItem(name: "session_state", value: session.sessionState),
        ]
        var req = URLRequest(url: comps.url!)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("WorkBuddy", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let access = json["access_token"] as? String ?? json["accessToken"] as? String, !access.isEmpty else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy：登录没有完成（未返回令牌）")
        }
        return WorkBuddyTokenStorage(
            accessToken: access,
            refreshToken: json["refresh_token"] as? String ?? json["refreshToken"] as? String,
            expireDate: Self.date(fromExpiresIn: json["expires_in"] ?? json["expiresIn"]),
            refreshExpireDate: Self.date(fromExpiresIn: json["refresh_expires_in"] ?? json["refreshExpiresIn"])
        )
    }

    /// POSTs a JSON body to an auth-v2 path and returns its JSON object. The
    /// identity service reports refusals with errno/error_description, so the
    /// HTTP status alone is not enough to tell success from failure.
    private func postAuth(_ path: String, body: [String: String]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: Self.authHost + path)!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("https://www.workbuddy.cn", forHTTPHeaderField: "Origin")
        req.setValue("https://www.workbuddy.cn/login", forHTTPHeaderField: "Referer")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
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
    @State private var pollTask: Task<Void, Never>?
    // [T-workbuddy-client-login] Phone + SMS sign-in, added beside the link
    // flow (which stays exactly as it was).
    @State private var mode = 1
    @State private var clientSession: WorkBuddyOAuthManager.ClientLoginSession?
    @State private var phone = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var secondsLeft = 0
    @State private var clientBusy = false
    @State private var clientStatus = "填手机号，点「发送验证码」"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("登录方式", selection: $mode) {
                    Text("链接登录").tag(0)
                    Text("客户端登录").tag(1)
                }
                .pickerStyle(.segmented)

                if mode == 0 {
                    linkFlow
                } else {
                    clientFlow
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
        .onChange(of: mode) { newMode in
            if newMode == 1 {
                pollTask?.cancel()
                beginClient()
            } else {
                begin()
            }
        }
        .onAppear {
            if mode == 1 { beginClient() } else { begin() }
        }
        .onDisappear { pollTask?.cancel() }
    }

    // MARK: - Client login flow

    @ViewBuilder
    private var clientFlow: some View {
        Text("用 WorkBuddy 客户端的方式登录：一条短信验证码即可，不需要打开浏览器。之后靠令牌自动续期，不用再收。")
            .font(.footnote)
            .foregroundStyle(.secondary)

        TextField("手机号", text: $phone)
            .keyboardType(.numberPad)
            .textContentType(.telephoneNumber)
            .textFieldStyle(.roundedBorder)

        HStack(spacing: 12) {
            Button {
                requestCode()
            } label: {
                Text(secondsLeft > 0 ? "\(secondsLeft) 秒后可重发" : "发送验证码")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(clientBusy || secondsLeft > 0 || phone.trimmingCharacters(in: .whitespaces).count < 5)

            TextField("验证码", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .textFieldStyle(.roundedBorder)
                .frame(width: 110)
        }

        Button {
            submitCode()
        } label: {
            Label("登录", systemImage: "arrow.right.circle.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(clientBusy || code.count == 0)

        HStack(spacing: 8) {
            if clientBusy { ProgressView() }
            Text(clientStatus)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }

        if let failure {
            Text(failure)
                .font(.footnote)
                .foregroundColor(.red)
        }
    }

    private func beginClient() {
        failure = nil
        codeSent = false
        clientBusy = true
        clientStatus = "正在申请登录状态…"
        Task {
            do {
                let s = try await WorkBuddyOAuthManager.shared.beginClientLogin()
                clientSession = s
                clientBusy = false
                clientStatus = "填手机号，点「发送验证码」"
            } catch {
                clientBusy = false
                failure = error.localizedDescription
            }
        }
    }

    private func requestCode() {
        guard let s = clientSession else {
            beginClient()
            return
        }
        let number = phone.trimmingCharacters(in: .whitespaces)
        clientBusy = true
        clientStatus = "正在发送…"
        failure = nil
        Task {
            do {
                try await WorkBuddyOAuthManager.shared.sendClientLoginCode(phone: number, session: s)
                clientBusy = false
                codeSent = true
                clientStatus = "验证码已发送"
                secondsLeft = 60
                while secondsLeft > 0 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    secondsLeft -= 1
                }
            } catch {
                clientBusy = false
                failure = error.localizedDescription
                clientStatus = "填手机号，点「发送验证码」"
            }
        }
    }

    private func submitCode() {
        guard let s = clientSession else {
            failure = "登录状态已过期，请重新发送验证码"
            beginClient()
            return
        }
        let number = phone.trimmingCharacters(in: .whitespaces)
        let entered = code.trimmingCharacters(in: .whitespaces)
        clientBusy = true
        clientStatus = "正在验证…"
        failure = nil
        Task {
            do {
                let storage = try await WorkBuddyOAuthManager.shared
                    .finishClientLogin(code: entered, phone: number, session: s)
                WorkBuddyOAuthManager.shared.saveLogin(storage, instanceId: instanceId)
                clientBusy = false
                clientStatus = "登录成功"
                dismiss()
                onResult(true)
            } catch {
                clientBusy = false
                failure = error.localizedDescription
                clientStatus = "验证码没有通过，可以再试一次"
            }
        }
    }

    // MARK: - Link flow (unchanged behaviour)

    @ViewBuilder
    private var linkFlow: some View {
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
                Button("重试") { startPolling(state: s.state) }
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

/// In-app browser for the WorkBuddy login page. WKWebView (not
/// SFSafariViewController) so the login page's own requests carry the
/// WorkBuddy client UA: the usage side is stamped from the session the
/// login page signs, and that page talks with the WebView's UA — a plain
/// SFSafariViewController would sign a web-client session (no usage side),
/// which is exactly what happened on runs 44-49.
struct WorkBuddyInAppBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIViewController {
        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = "WorkBuddy/5.5.6"
        webView.load(URLRequest(url: url))

        let vc = UIViewController()
        vc.view = webView
        vc.view.backgroundColor = .systemBackground

        // Done button to close the sheet (SFSafariViewController provided one).
        // UIBarButtonItem has no closure initializer — use the Objective-C
        // target/action pair with an explicit handler object.
        let done = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: vc,
            action: #selector(UIViewController.dismissSelf))
        vc.navigationItem.rightBarButtonItem = done
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        return nav
    }

    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}
