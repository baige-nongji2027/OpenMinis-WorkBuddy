import Foundation

/// Persisted WorkBuddy login credential (SMS/plugin auth token + refresh token).
struct WorkBuddyTokenStorage: Codable {
    let accessToken: String
    let refreshToken: String?
    let expireDate: Date?
    let refreshExpireDate: Date?

    /// Refresh 5 minutes early, matching the other OAuth providers in Minis.
    var isExpired: Bool {
        guard let expire = expireDate else { return false }
        return expire < Date().addingTimeInterval(5 * 60)
    }
}

extension WorkBuddyTokenStorage: RefreshableOAuthToken {}
