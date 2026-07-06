import WeeveCore
import WeeveDesignSystem

/// Maps the domain's device source onto the design system's badge type —
/// the one place these two vocabularies meet.
extension DeviceSource {
    var badgeType: SourceType {
        switch self {
        case .mac: return .mac
        case .iPhone: return .iPhone
        case .iPad: return .iPad
        }
    }
}
