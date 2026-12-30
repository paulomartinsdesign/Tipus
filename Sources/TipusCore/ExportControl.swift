import Foundation

public enum ExportInterruption: LocalizedError, Equatable {
    case cancelled, timedOut

    public var errorDescription: String? {
        switch self {
        case .cancelled: return "Exportação cancelada."
        case .timedOut: return "A exportação excedeu o tempo limite. Verifique o Python e as ferramentas de exportação ou tente exportar menos instâncias por vez."
        }
    }
}

/// One control per export. The synchronous exporter and its nested tool calls
/// share a deadline without sharing cancellation with another document.
public final class ExportControl: @unchecked Sendable {
    @TaskLocal static var current: ExportControl?
    private let lock = NSLock()
    private let deadline: TimeInterval
    private var interruption: ExportInterruption?
    private var publishing = false

    public init(timeout: TimeInterval = 600) {
        deadline = ProcessInfo.processInfo.systemUptime + (timeout.isFinite ? max(0, timeout) : 600)
    }

    /// After publication starts the complete batch must commit or roll back.
    @discardableResult public func cancel() -> Bool { interrupt(.cancelled) }

    @discardableResult func interrupt(_ reason: ExportInterruption) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !publishing, interruption == nil else { return false }
        interruption = reason
        return true
    }

    func check(beginPublishing: Bool = false) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !publishing else { return }
        if let interruption { throw interruption }
        if ProcessInfo.processInfo.systemUptime >= deadline {
            interruption = .timedOut
            throw ExportInterruption.timedOut
        }
        if beginPublishing { publishing = true }
    }

    func perform<T>(_ body: () throws -> T) throws -> T {
        try Self.$current.withValue(self) {
            try check()
            do {
                let result = try body()
                try check()
                return result
            } catch {
                // An optional Python probe can hide its own error. Never treat
                // cancellation or a timeout as an ordinary missing dependency.
                try check()
                throw error
            }
        }
    }
}
