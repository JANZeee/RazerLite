import Foundation

/// One read reservation. The lock guards the cancellation flag and handlers, never a
/// synchronous IOKit call. Already submitted I/O must finish on the serial queue.
final class HIDReadScope: @unchecked Sendable {
    @TaskLocal static var current: HIDReadScope?

    private let lock = NSLock()
    private var cancelled = false
    private var handlers: [UUID: @Sendable () -> Void] = [:]

    func cancel() {
        let pending = lock.withLock {
            cancelled = true
            defer { handlers.removeAll() }
            return handlers
        }
        for handler in pending.values { handler() }
    }

    /// Cancellable OS processes can be stopped even after leaving the dispatch queue.
    /// Only invoke callbacks outside the lock. HID transfers still finish synchronously.
    func onCancel(_ handler: @escaping @Sendable () -> Void) throws -> UUID {
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            let id = UUID()
            handlers[id] = handler
            return id
        }
    }

    func removeHandler(_ id: UUID) {
        lock.withLock { handlers[id] = nil }
    }

    func checkCancellation() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
    }

    /// Dispatch does not inherit task locals. Standalone callers get a fresh
    /// scope so cancelling a direct read also revokes its queued transfers.
    static func perform<Value: Sendable>(_ read: @escaping @Sendable (HIDReadScope) -> Value) async -> Value {
        let scope = current ?? HIDReadScope()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                HIDOperationExecutor.queue.async {
                    continuation.resume(returning: read(scope))
                }
            }
        } onCancel: { scope.cancel() }
    }

    func open(_ interface: HIDInterface,
              using factory: (HIDInterface) throws -> any HIDFeatureTransport) throws -> any HIDFeatureTransport {
        try checkCancellation()
        return ScopedReadTransport(base: try factory(interface), scope: self)
    }
}

/// Installed only by read services. Confirmed writes and their verification
/// queries share the same protocol clients but use their own transport.
private final class ScopedReadTransport: HIDFeatureTransport {
    let base: any HIDFeatureTransport
    let scope: HIDReadScope

    init(base: any HIDFeatureTransport, scope: HIDReadScope) {
        self.base = base
        self.scope = scope
    }

    func send(_ bytes: [UInt8], reportID: Int) throws {
        try scope.checkCancellation()
        try base.send(bytes, reportID: reportID)
    }

    func receive(reportID: Int, length: Int) throws -> [UInt8] {
        try scope.checkCancellation()
        let response = try base.receive(reportID: reportID, length: length)
        try scope.checkCancellation()
        return response
    }

    func close() { base.close() }
}
