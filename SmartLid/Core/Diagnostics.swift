import Foundation
import OSLog

public enum SmartLidLog {
    public static let subsystem = "com.yuyuapps.SmartLid"

    public static let sensor = Logger(subsystem: subsystem, category: "sensor")
    public static let display = Logger(subsystem: subsystem, category: "display")
    public static let automation = Logger(subsystem: subsystem, category: "automation")
    public static let audio = Logger(subsystem: subsystem, category: "audio")
    public static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
}

public struct DiagnosticEntry: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let category: String
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), category: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.message = message
    }
}

public final class DiagnosticsRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [DiagnosticEntry] = []
    private let maxEntries: Int

    public init(maxEntries: Int = 200) {
        self.maxEntries = maxEntries
    }

    public func record(category: String, message: String) {
        lock.lock()
        defer { lock.unlock() }
        entries.append(DiagnosticEntry(category: category, message: message))
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    public func recentEntries() -> [DiagnosticEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    public static func currentMacModelIdentifier() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Unknown" }
        var buffer = [UInt8](repeating: 0, count: size)
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        return String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
    }

    public static func currentOSVersionString() -> String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }
}
