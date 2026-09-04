import Foundation

public struct DiagnosticEvent: Codable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let level: String
    public let message: String

    public init(level: String, message: String) {
        self.id = UUID()
        self.date = Date()
        self.level = level
        self.message = message
    }
}

public final class DiagnosticsLog: @unchecked Sendable {
    public static let shared = DiagnosticsLog()
    private let lock = NSLock()
    private var storage: [DiagnosticEvent] = []
    private let capacity = 200

    private init() {}

    public func record(_ level: String = "info", _ message: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.append(DiagnosticEvent(level: level, message: message))
        if storage.count > capacity {
            storage.removeFirst(storage.count - capacity)
        }
    }

    public var events: [DiagnosticEvent] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
