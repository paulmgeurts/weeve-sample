import SwiftUI

public enum SourceType {
    case iPhone
    case iPad
    case mac

    var tint: Color {
        switch self {
        case .iPhone, .iPad: return WeeveColor.accent
        case .mac: return WeeveColor.macAccent
        }
    }
}

/// Small capsule badge with an icon, used for device-source labels.
public struct Badge: View {
    private let type: SourceType
    private let text: String
    private let systemImage: String

    public init(type: SourceType, _ text: String, systemImage: String) {
        self.type = type
        self.text = text
        self.systemImage = systemImage
    }

    public var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, WeeveSpacing.small)
            .padding(.vertical, 3)
            .background(type.tint.opacity(0.15), in: .capsule)
            .foregroundStyle(type.tint)
    }
}

#Preview {
    HStack {
        Badge(type: .mac, "Mac", systemImage: "macbook")
        Badge(type: .iPhone, "iPhone", systemImage: "iphone")
    }
    .padding()
}
