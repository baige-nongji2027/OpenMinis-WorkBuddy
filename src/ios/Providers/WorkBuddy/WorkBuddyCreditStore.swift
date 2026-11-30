//
//  WorkBuddyCreditStore.swift
//  MinisApp
//
//  [T-workbuddy-credit] Live credit balance for the WorkBuddy provider.
//  One endpoint, one number: POST /billing/meter/get-user-resource-summary
//  (no /v2 prefix) with Bearer <access token> and X-User-Id (the JWT payload's
//  "sub") — both verified against the live server with anonymous probes and
//  the account-switcher implementation. The response carries data.TotalCredits
//  as a decimal string.
//
//  Deliberately NOT part of the Quota subsystem: that machinery models
//  subjects / pools / bindings for vendors with multi-currency ledgers; the
//  WorkBuddy plan has one credit number, so a small store with an explicit
//  refresh button (no background polling — each call costs nothing but keeps
//  traffic honest) is the right size.
//

import Foundation

@MainActor
final class WorkBuddyCreditStore: ObservableObject {
    static let shared = WorkBuddyCreditStore()

    enum Phase: Equatable {
        case idle
        case loading
        case loaded(credits: String, at: Date)
        case failed(String)
    }

    /// One phase per provider instance, keyed by instanceId, held for the
    /// app's lifetime: leaving the detail page must NOT drop the last query
    /// (reported: each visit started from idle again and the previous balance
    /// was lost). The dictionary replaces the per-view @StateObject approach —
    /// that scoped the state to the page's lifetime, which is exactly wrong
    /// for a "remember the last query" requirement.
    @Published private(set) var phases: [String: Phase] = [:]

    func phase(instanceId: String) -> Phase {
        phases[instanceId] ?? .idle
    }

    private func setPhase(_ p: Phase, instanceId: String) {
        phases[instanceId] = p
    }

    func refresh(instanceId: String) async {
        setPhase(.loading, instanceId: instanceId)
        do {
            let token = try await WorkBuddyOAuthManager.shared.validAccessToken(instanceId: instanceId)
            let credits = try await Self.fetchCredits(token: token)
            setPhase(.loaded(credits: credits, at: Date()), instanceId: instanceId)
        } catch {
            setPhase(.failed(error.localizedDescription), instanceId: instanceId)
        }
    }

    // MARK: - Endpoint

    /// POST /billing/meter/get-user-resource-summary on copilot.tencent.com
    /// (no /v2 — the billing endpoints hang off the bare host). The server
    /// answers 401 without X-User-Id even with a valid bearer token; the user
    /// id is the JWT payload's "sub" claim.
    static func fetchCredits(token: String, timeout: TimeInterval = 15) async throws -> String {
        guard let url = URL(string: "https://copilot.tencent.com/billing/meter/get-user-resource-summary") else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 积分接口地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("WorkBuddy", forHTTPHeaderField: "User-Agent")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let uid = Self.userId(fromToken: token) {
            req.setValue(uid, forHTTPHeaderField: "X-User-Id")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: [String: String]())

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
            let body = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 积分查询失败 HTTP \(status) \(body)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any] else {
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 积分响应格式异常")
        }
        // TotalCredits comes back as a long decimal string; trim to 2 places.
        let raw: String
        switch payload["TotalCredits"] {
        case let s as String: raw = s
        case let n as NSNumber: raw = n.stringValue
        default:
            throw LLMError.invalidAPIKey(detail: "WorkBuddy: 响应里没有 TotalCredits")
        }
        guard let value = Double(raw) else { return raw }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = value == value.rounded() ? 0 : 2
        return formatter.string(from: NSNumber(value: value)) ?? raw
    }

    /// The "sub" claim of the JWT payload (base64url, no signature check —
    /// the id travels back to the same server that issued the token).
    static func userId(fromToken token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var body = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while body.count % 4 != 0 { body += "=" }
        guard let data = Data(base64Encoded: body),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = json["sub"] as? String, !sub.isEmpty else { return nil }
        return sub
    }
}
