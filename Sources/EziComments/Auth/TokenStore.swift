import Foundation

/// The values the SDK keeps between launches, one per project.
enum TokenSlot: String, CaseIterable, Sendable {
    /// The bearer token of the signed-in reviewer.
    case session
    /// Tokens whose sign-out did not reach the server, as a JSON array, retried at launch.
    case pendingRevocations = "pending-revocations"
}

/// Secure storage for the bearer token. Implementations never log the values.
protocol TokenStore: Sendable {
    func read(_ slot: TokenSlot) throws -> String?
    func write(_ value: String, to slot: TokenSlot) throws
    /// Removes the value; succeeds when there is none.
    func delete(_ slot: TokenSlot) throws
}

extension TokenStore {
    /// The current bearer token; nil when none is stored or the store cannot be read.
    var sessionToken: String? {
        (try? read(.session)) ?? nil
    }

    func pendingRevocations() throws -> [String] {
        guard let stored = try read(.pendingRevocations) else { return [] }
        // An unreadable list holds nothing usable; dropping it only leaves sessions to expire.
        return (try? JSONDecoder().decode([String].self, from: Data(stored.utf8))) ?? []
    }

    func setPendingRevocations(_ tokens: [String]) throws {
        if tokens.isEmpty {
            try delete(.pendingRevocations)
            return
        }
        let data = try JSONEncoder().encode(tokens)
        try write(String(decoding: data, as: UTF8.self), to: .pendingRevocations)
    }
}

/// Keeps values in memory only: for tests and for hosts that opt out of persistence.
final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    // Guarded by `lock`; the class is Sendable because every access takes it.
    private var values: [TokenSlot: String] = [:]
    private let lock = NSLock()

    init(values: [TokenSlot: String] = [:]) {
        self.values = values
    }

    func read(_ slot: TokenSlot) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return values[slot]
    }

    func write(_ value: String, to slot: TokenSlot) throws {
        lock.lock()
        defer { lock.unlock() }
        values[slot] = value
    }

    func delete(_ slot: TokenSlot) throws {
        lock.lock()
        defer { lock.unlock() }
        values[slot] = nil
    }
}
