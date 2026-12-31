public enum AIDIOSPlatform: String, Sendable, Equatable {
    case iOS
    case macOS
    case other

    public static var current: AIDIOSPlatform {
        #if os(iOS)
        return .iOS
        #elseif os(macOS)
        return .macOS
        #else
        return .other
        #endif
    }

    public static var supportsUIKit: Bool {
        #if os(iOS) && canImport(UIKit)
        return true
        #else
        return false
        #endif
    }
}
