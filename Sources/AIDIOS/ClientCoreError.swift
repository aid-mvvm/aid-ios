import Foundation

public enum ClientCoreError<DomainError: Error & Sendable>: Error, Sendable, LocalizedError {
    case domain(DomainError)
    case unmapped(message: String)

    public static func map(_ error: any Error) -> Self {
        if let selfError = error as? Self {
            return selfError
        }
        if let domainError = error as? DomainError {
            return .domain(domainError)
        }
        return .unmapped(message: String(describing: error))
    }

    public var domainError: DomainError? {
        switch self {
        case .domain(let domainError):
            return domainError
        case .unmapped:
            return nil
        }
    }

    public var errorDescription: String? {
        switch self {
        case .domain(let domainError):
            return (domainError as? LocalizedError)?.errorDescription ?? String(describing: domainError)
        case .unmapped(let message):
            return message
        }
    }
}

extension ClientCoreError: Equatable where DomainError: Equatable {}

extension ClientCoreError: Hashable where DomainError: Hashable {}
