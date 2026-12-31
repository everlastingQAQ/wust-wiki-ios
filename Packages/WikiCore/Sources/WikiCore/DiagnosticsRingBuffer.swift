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
            var fields = [entry.timestampISO8601, entry.appVersion, entry.commitShort, entry.channel.rawValue,
                          entry.osVersion, entry.action.rawValue, entry.outcome.rawValue, String(entry.durationMs),
                          entry.requestId.uuidString]
            if let login = entry.schoolLogin {
                fields.append("reason=" + login.reasons.map(\.rawValue).joined(separator: "|"))
                fields.append("hostCount=\(login.hostCount)")
                fields.append("cookies=" + login.cookieNames.map(\.rawValue).joined(separator: ","))
            }
            if let sync = entry.schoolSync {
                fields.append("stage=" + sync.stage.rawValue)
                if let reason = sync.reason { fields.append("reason=" + reason.rawValue) }
                if let status = sync.httpStatus { fields.append("status=\(status)") }
                fields += DiagnosticsEntry.SchoolSync.Flag.allCases.map { "\($0.rawValue)=\(sync.presence($0).rawValue)" }
                if !sync.markers.isEmpty {
                    fields.append("result=" + sync.markers.map(\.rawValue).joined(separator: "|"))
                }
            }
            return fields.joined(separator: " ")
        }.joined(separator: "\n")
    }
}
