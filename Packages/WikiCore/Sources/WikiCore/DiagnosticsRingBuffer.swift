import Foundation
import WikiContract

public actor DiagnosticsRingBuffer {
    private var storage: [DiagnosticsEntry] = []
    private var cursor = 0

    public init() {}

    public func append(_ entry: DiagnosticsEntry) {
        if storage.count < 200 {
            storage.append(entry)
        } else {
            storage[cursor] = entry
            cursor = (cursor + 1) % 200
        }
    }

    public func clear() {
        storage.removeAll()
        cursor = 0
    }

    public func entries(outcome: DiagnosticsEntry.Outcome? = nil) -> [DiagnosticsEntry] {
        let ordered = Array(storage.dropFirst(cursor)) + storage.prefix(cursor)
        return ordered.filter { outcome == nil || $0.outcome == outcome }
    }

    public func report(outcome: DiagnosticsEntry.Outcome? = nil) -> String {
        entries(outcome: outcome).map { entry in
            [entry.timestampISO8601, entry.appVersion, entry.commitShort, entry.channel.rawValue,
             entry.osVersion, entry.action.rawValue, entry.outcome.rawValue, String(entry.durationMs),
             entry.requestId.uuidString].joined(separator: " ")
        }.joined(separator: "\n")
    }
}
