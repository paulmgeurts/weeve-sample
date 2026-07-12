import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// The device a transcript was recorded on. Displayed as a badge in the
/// library so users can tell Mac recordings from iPhone recordings.
public enum DeviceSource: String, Codable, Hashable, Sendable, CaseIterable {
    case mac
    case iPhone
    case iPad

    @MainActor
    public static var current: DeviceSource {
        #if os(macOS)
        return .mac
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #endif
    }

    public var displayName: String {
        switch self {
        case .mac: return "Mac"
        case .iPhone: return "iPhone"
        case .iPad: return "iPad"
        }
    }

    public var symbolName: String {
        switch self {
        case .mac: return "macbook"
        case .iPhone: return "iphone"
        case .iPad: return "ipad"
        }
    }
}
