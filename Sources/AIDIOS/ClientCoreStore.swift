import Combine
import Foundation

private final class ObserverRegistration<Binding: ClientCoreBinding>: @unchecked Sendable {
    private let lock = NSLock()
    private var binding: Binding
    private var token: Binding.ObserverToken?

    init(binding: Binding) {
        self.binding = binding
        self.token = nil
    }

    func setToken(_ token: Binding.ObserverToken) {
        lock.lock()
        defer { lock.unlock() }
        self.token = token
    }

    @discardableResult
    func unregister() -> Bool {
        lock.lock()
        guard let token else {
            lock.unlock()
            return false
        }
        self.token = nil
        let binding = self.binding
        lock.unlock()
        return binding.removeSnapshotObserver(token)
    }
}

@MainActor
public final class ClientCoreStore<Binding: ClientCoreBinding>: ObservableObject {
    private let binding: Binding
    private let registration: ObserverRegistration<Binding>

    @Published public private(set) var snapshot: Binding.Snapshot
    @Published public private(set) var lastError: ClientCoreError<Binding.Failure>?

    public var state: Binding.Snapshot.State {
        snapshot.state
    }

    public var revision: Binding.Snapshot.Revision {
        snapshot.revision
    }

    public var isClosed: Bool {
        snapshot.closed
    }

    public init(binding: Binding) {
        self.binding = binding
        self.snapshot = binding.snapshot()
        self.lastError = nil
        self.registration = ObserverRegistration(binding: binding)

        let token = binding.addSnapshotObserver { [weak self] incoming in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.applySnapshot(incoming)
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.applySnapshot(incoming)
                    }
                }
            }
        }
        registration.setToken(token)
    }

    deinit {
        registration.unregister()
    }

    @discardableResult
    public func dispatch(_ event: Binding.Event) throws -> Binding.DispatchOutcome {
        do {
            let outcome = try binding.dispatch(event: event)
            lastError = nil
            applySnapshot(binding.snapshot())
            return outcome
        } catch {
            let mapped = ClientCoreError<Binding.Failure>.map(error)
            lastError = mapped
            throw mapped
        }
    }

    public func clearError() {
        lastError = nil
    }

    public func refreshSnapshot() {
        applySnapshot(binding.snapshot())
    }

    @discardableResult
    public func close() -> [Binding.CancelEffect] {
        let cancelled = binding.close()
        registration.unregister()
        applySnapshot(binding.snapshot())
        return cancelled
    }

    private func applySnapshot(_ incoming: Binding.Snapshot) {
        if incoming.revision > snapshot.revision || (incoming.revision == snapshot.revision && incoming != snapshot) {
            snapshot = incoming
        }
    }
}
