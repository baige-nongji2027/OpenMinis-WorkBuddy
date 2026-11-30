import Foundation
import AuthenticationServices
import UIKit

/// Account login for WorkBuddy (CodeBuddy China plan).
///
/// Flow observed from Apelin 0.4.10:
///   1. POST /v2/plugin/auth/state?platform=workbuddy → {state, authUrl}
///   2. append version + a locally generated 32-hex loginSessionId
///   3. ASWebAuthenticationSession opens that URL (callback only closes the sheet)
///   4. poll GET /v2/plugin/auth/token?loginSessionId=<hex> until code 0
///   5. refresh via POST /v2/plugin/auth/token/refresh
///      with X-Refresh-Token and X-Auth-Refresh-Source headers.
@MainActor
final class WorkBuddyOAuthManager: NSObject, ObservableObject {
    static let shared = WorkBuddyOAuthManager()
    private override init() { super.init() }

    private let apiHost = "https://www.workbuddy.cn"
    private let callbackScheme = "com.zx.openminis.workbuddy" // already in Info.plist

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

    func login(instanceId: String) async throws {
        let (authUrl, sessionId) = try await requestAuthURL()
        let url = URL(string: authUrl + "&version=2.0.0&loginSessionId=" + sessionId)!

        let authSession = ASWebAuthenticationSession(
            url: url, callbackURLScheme: callbackScheme) { _, _ in }
        authSession.presentationContextProvider = self
        authSession.prefersEphemeralWebBrowserSession = false
        guard authSession.start() else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 无法打开登录页")
        }

        // Login completion is delivered by polling, not by the callback URL.
        for _ in 0..<150 { // 5 minutes at 2s intervals
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let result = try await poll(sessionId: sessionId)
            if result.code == 0, let d = result.data {
                let storage = WorkBuddyTokenStorage(
                    accessToken: d["accessToken"] as? String ?? "",
                    refreshToken: d["refreshToken"] as? String,
                    expireDate: Self.date(fromExpiresIn: d["expiresIn"]),
                    refreshExpireDate: Self.date(fromExpiresIn: d["refreshExpiresIn"])
                )
                guard !storage.accessToken.isEmpty else { continue }
                ProviderKeychainHelper.saveOAuthToken(storage, instanceId: instanceId)
                return
            }
            if result.code == 11217 { continue } // login ing...
            throw LLMError.invalidAPIKey(detail: result.msg ?? "WorkBuddy: 登录失败")
        }
        throw LLMError.invalidAPIKey(detail: "WorkBuddy: 登录超时")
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
              let authUrl = d["authUrl"] as? String else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 登录会话申请失败")
        }
        let sessionId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        return (authUrl, sessionId)
    }

    private func poll(sessionId: String) async throws -> (code: Int, msg: String?, data: [String: Any]?) {
        let url = URL(string: "\(apiHost)/v2/plugin/auth/token?loginSessionId=\(sessionId)")!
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

extension WorkBuddyOAuthManager: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIWindow()
    }
}
