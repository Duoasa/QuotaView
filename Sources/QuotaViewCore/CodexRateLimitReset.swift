import CryptoKit
import Foundation

public struct CodexResetAccountResponse: Decodable, Sendable {
    public struct Account: Decodable, Sendable, Equatable {
        public let type: String
        public let email: String?
        let planType: String?
        let workspaceId: String?
        let accountId: String?
    }
    public let account: Account?
    var scope: String? {
        guard let account, account.type == "chatgpt",
              let email = account.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty else { return nil }
        return SHA256.hash(data: Data(email.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
    }
    /// Without a workspace identifier, a shared plan cannot safely reuse history across refreshes.
    func historyScope(plan: String?) -> String? {
        guard let user = scope else { return nil }
        if let workspace = account?.workspaceId ?? account?.accountId, !workspace.isEmpty {
            return SHA256.hash(data: Data((user + ":" + workspace).utf8)).map { String(format: "%02x", $0) }.joined()
        }
        guard let plan, Self.isPersonalPlan(plan) else { return nil }
        return user
    }
    fileprivate static func isPersonalPlan(_ plan: String) -> Bool {
        personalPlans.contains(plan.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_"))
    }
    private static let personalPlans: Set<String> = ["free", "go", "plus", "pro", "prolite", "pro_lite",
        "pro_5x", "pro100", "pro_100", "pro_20x", "pro200", "pro_200", "pro500", "pro_500", "promax", "pro_max", "proplus", "pro_plus"]
}

/// Used only to select already verified local history. No token or email is persisted.
public struct CodexLocalHistoryAccount: Equatable, Sendable {
    public let key: String
    private let userScope: String
    private let workspaceScope: String
    private let personalPlan: Bool?

    public func matches(_ serverScope: String) -> Bool { serverScope == workspaceScope || (serverScope == userScope && personalPlan != false) }

    public func canBindQuota(to serverScope: String) -> Bool {
        serverScope == workspaceScope || (serverScope == userScope && personalPlan == true)
    }

    func conflicts(with response: CodexResetAccountResponse) -> Bool {
        guard response.scope == userScope else { return true }
        if let workspace = response.account?.workspaceId ?? response.account?.accountId, !workspace.isEmpty {
            return response.historyScope(plan: nil) != workspaceScope
        }
        return false
    }

    public static func authURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let home = environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        return home.appendingPathComponent("auth.json")
    }

    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> Self? {
        guard let file = try? FileHandle(forReadingFrom: authURL(environment: environment)) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 262_145), data.count <= 262_144 else { return nil }
        return decode(data)
    }

    public static func decode(_ data: Data) -> Self? {
        guard let auth = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (auth["auth_mode"] as? String ?? "chatgpt") == "chatgpt",
              let tokens = auth["tokens"] as? [String: Any], let workspace = tokens["account_id"] as? String, !workspace.isEmpty,
              let token = tokens["id_token"] as? String else { return nil }
        let parts = token.components(separatedBy: ".")
        guard parts.count == 3 else { return nil }
        var encoded = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let bytes = Data(base64Encoded: encoded), let claims = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let subject = claims["sub"] as? String, !subject.isEmpty,
              let email = (claims["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty,
              let identity = claims["https://api.openai.com/auth"] as? [String: Any],
              identity["chatgpt_account_id"] as? String == workspace else { return nil }
        func hash(_ string: String) -> String {
            SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let user = hash(email.lowercased())
        return Self(key: hash(subject + ":" + workspace), userScope: user, workspaceScope: hash(user + ":" + workspace),
                    personalPlan: (identity["chatgpt_plan_type"] as? String).map(CodexResetAccountResponse.isPersonalPlan))
    }
}

public enum CodexResetOutcome: String, Decodable, Sendable {
    case reset, alreadyRedeemed, nothingToReset, noCredit
}

public protocol CodexResetTransport: Sendable {
    func readResetAccount() async throws -> CodexResetAccountResponse
    func readResetLimits() async throws -> AccountRateLimitsResponse
    func consumeResetCredit(creditID: String, idempotencyKey: String) async throws -> CodexResetOutcome
    func stopResetConnection() async
}

public enum CodexResetError: Error, Equatable, Sendable {
    case disabledByPreference, busy, signInRequired, accountChanged, noCredit, creditDetailsUnavailable
    case confirmationExpired, storageUnavailable, unsupported, connectionFailed, outcomeUnknown
}

public struct CodexResetPreparation: Equatable, Sendable {
    public let id: UUID
    public let availableCount: Int
    public let isRetry: Bool
    let accountScope: String
    let creditID: String
    let preparedAt: Date
}

/// A reset is never scheduled or retried automatically. A persisted attempt pins
/// both the opaque credit and idempotency key until its outcome is known.
public actor CodexRateLimitResetCoordinator {
    private struct Attempt: Codable {
        let id: UUID
        let accountScope: String
        let creditID: String
    }
    private let client: any CodexResetTransport
    private let journalURL: URL
    private let isConsumptionAllowed: @MainActor @Sendable () -> Bool
    private var prepared: CodexResetPreparation?
    private var busy = false

    public init(client: any CodexResetTransport, journalURL: URL,
                isConsumptionAllowed: @escaping @MainActor @Sendable () -> Bool = { true }) {
        self.client = client
        self.journalURL = journalURL
        self.isConsumptionAllowed = isConsumptionAllowed
    }

    public func prepare(now: Date = Date()) async throws -> CodexResetPreparation {
        guard !busy else { throw CodexResetError.busy }
        busy = true
        prepared = nil
        defer { busy = false }
        do {
            guard await isConsumptionAllowed() else { throw CodexResetError.disabledByPreference }
            guard let scope = try await client.readResetAccount().scope else { throw CodexResetError.signInRequired }
            let limits = try await client.readResetLimits()
            guard try await client.readResetAccount().scope == scope else { throw CodexResetError.accountChanged }
            let pending = try loadAttempt()
            if let pending, pending.accountScope != scope { throw CodexResetError.accountChanged }
            let count = limits.rateLimitResetCredits?.availableCount ?? 0
            let creditID: String
            if let pending {
                // The original credit may already be redeemed. Let the server
                // reconcile that exact key, even when the current count is zero.
                creditID = pending.creditID
            } else {
                guard let summary = limits.rateLimitResetCredits else { throw CodexResetError.creditDetailsUnavailable }
                guard summary.availableCount > 0 else { throw CodexResetError.noCredit }
                guard let credit = eligibleCredits(summary, now: now).first else { throw CodexResetError.creditDetailsUnavailable }
                creditID = credit.id
            }
            let value = CodexResetPreparation(id: pending?.id ?? UUID(), availableCount: max(0, count),
                isRetry: pending != nil, accountScope: scope, creditID: creditID, preparedAt: now)
            prepared = value
            await client.stopResetConnection()
            return value
        } catch let error as CodexResetError { await client.stopResetConnection(); throw error }
        catch { await client.stopResetConnection(); throw Self.readError(error) }
    }

    /// Only a matching, freshly presented confirmation can enter this method.
    public func execute(_ confirmation: CodexResetPreparation, now: Date = Date()) async throws -> CodexResetOutcome {
        guard !busy else { throw CodexResetError.busy }
        guard prepared == confirmation,
              now.timeIntervalSince(confirmation.preparedAt) >= 0,
              now.timeIntervalSince(confirmation.preparedAt) <= 60 else { throw CodexResetError.confirmationExpired }
        busy = true
        prepared = nil
        defer { busy = false }
        do {
            guard await isConsumptionAllowed() else { throw CodexResetError.disabledByPreference }
            guard try await client.readResetAccount().scope == confirmation.accountScope else { throw CodexResetError.accountChanged }
            if !confirmation.isRetry {
                let limits = try await client.readResetLimits()
                guard let summary = limits.rateLimitResetCredits else { throw CodexResetError.creditDetailsUnavailable }
                guard summary.availableCount > 0 else { throw CodexResetError.noCredit }
                guard eligibleCredits(summary, now: now).contains(where: { $0.id == confirmation.creditID }) else {
                    throw CodexResetError.creditDetailsUnavailable
                }
                guard try await client.readResetAccount().scope == confirmation.accountScope else { throw CodexResetError.accountChanged }
            }
            guard await isConsumptionAllowed() else { throw CodexResetError.disabledByPreference }
            let pending = try loadAttempt()
            guard pending?.id == (confirmation.isRetry ? confirmation.id : nil) else { throw CodexResetError.outcomeUnknown }
            try Task.checkCancellation()
            try saveAttempt(Attempt(id: confirmation.id, accountScope: confirmation.accountScope, creditID: confirmation.creditID))
        } catch let error as CodexResetError { await client.stopResetConnection(); throw error }
        catch { await client.stopResetConnection(); throw Self.readError(error) }

        do {
            let outcome = try await client.consumeResetCredit(creditID: confirmation.creditID, idempotencyKey: confirmation.id.uuidString)
            try FileManager.default.removeItem(at: journalURL)
            await client.stopResetConnection()
            return outcome
        } catch let error as CodexAppServerClient.ClientError {
            await client.stopResetConnection()
            if case .server(code: -32601, message: _) = error {
                // Method-not-found proves this server could not redeem anything.
                try? FileManager.default.removeItem(at: journalURL)
                throw CodexResetError.unsupported
            }
            throw CodexResetError.outcomeUnknown
        } catch {
            await client.stopResetConnection()
            // Includes malformed replies, transport failures and an unsuccessful
            // journal cleanup. Never substitute a new key after an ambiguous call.
            throw CodexResetError.outcomeUnknown
        }
    }

    private func eligibleCredits(_ summary: RateLimitResetCreditsSummary, now: Date) -> [RateLimitResetCredit] {
        summary.eligibleCredits(at: now)
    }

    private func loadAttempt() throws -> Attempt? {
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return nil }
        do { return try JSONDecoder().decode(Attempt.self, from: Data(contentsOf: journalURL)) }
        catch { throw CodexResetError.storageUnavailable }
    }

    private func saveAttempt(_ attempt: Attempt) throws {
        do {
            try FileManager.default.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(attempt).write(to: journalURL, options: .atomic)
        } catch { throw CodexResetError.storageUnavailable }
    }

    private static func readError(_ error: Error) -> CodexResetError {
        if let error = error as? CodexAppServerClient.ClientError,
           case .server(code: -32601, message: _) = error { return .unsupported }
        return .connectionFailed
    }
}
