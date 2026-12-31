import Foundation
import WikiContract

/// Follows one refresh through the portal. It accepts enum cases, flags and a status code only,
/// so a page, URL, field, cookie or identifier can never reach a diagnostic entry.
public final class SchoolSyncTrace: @unchecked Sendable {
    public typealias Entry = DiagnosticsEntry.SchoolSync

    /// The guard that rejects a page is often deep inside a synchronous parser.
    @TaskLocal static var current: SchoolSyncTrace?

    private struct State {
        var stage: Entry.Stage
        var reason: Entry.Reason?
        var status: Int?
        var flags: [Entry.Flag: Bool] = [:]
        var warning: Entry?
    }

    private let lock = NSLock()
    private var state: State

    public init(_ stage: Entry.Stage = .termGet) { state = State(stage: stage) }

    public func enter(_ stage: Entry.Stage) {
        lock.withLock {
            state.stage = stage
            state.reason = nil
            state.status = nil
        }
    }

    public func flag(_ flag: Entry.Flag, _ present: Bool) {
        lock.withLock { state.flags[flag] = present }
    }

    func note(_ reason: Entry.Reason) {
        lock.withLock { state.reason = reason }
    }

    func received(_ status: Int) {
        lock.withLock { state.status = status }
    }

    /// Keep an optional step's failure apart from the outcome of the whole refresh.
    func warn(_ error: SchoolSyncError) {
        lock.withLock {
            state.warning = entry(reason: state.reason ?? Self.reason(error), markers: [])
        }
    }

    func adopt(_ other: SchoolSyncTrace) {
        let copy = other.lock.withLock { other.state }
        lock.withLock { state = copy }
    }

    public var warning: Entry? { lock.withLock { state.warning } }

    public func success(_ stage: Entry.Stage, markers: Set<Entry.Marker> = []) -> Entry {
        lock.withLock { Entry(stage: stage, flags: state.flags, markers: markers) }
    }

    public func failure(_ error: SchoolSyncError, reason: Entry.Reason? = nil,
                        markers: Set<Entry.Marker> = []) -> Entry {
        lock.withLock {
            entry(reason: reason ?? state.reason ?? Self.reason(error),
                  markers: error == .sessionExpired ? markers.union([.sessionExpired]) : markers)
        }
    }

    private func entry(reason: Entry.Reason, markers: Set<Entry.Marker>) -> Entry {
        Entry(stage: state.stage, reason: reason, httpStatus: state.status, flags: state.flags, markers: markers)
    }

    private static func reason(_ error: SchoolSyncError) -> Entry.Reason {
        switch error {
        case .invalidCredentials, .challengeRequired, .sessionExpired: .expired
        case .cancelled, .challengeCancelled: .cancelled
        case .networkFailure: .network
        case .rateLimited: .rateLimited
        case .serviceUnavailable: .maintenance
        case .parseFailure, .unsupportedPortalResponse: .unreadable
        case .storageFailure: .storage
        }
    }
}

extension SchoolSyncError {
    /// Name the failing guard before the error loses its context.
    static func at(_ reason: DiagnosticsEntry.SchoolSync.Reason,
                   _ error: Self = .unsupportedPortalResponse) -> Self {
        SchoolSyncTrace.current?.note(reason)
        return error
    }
}
