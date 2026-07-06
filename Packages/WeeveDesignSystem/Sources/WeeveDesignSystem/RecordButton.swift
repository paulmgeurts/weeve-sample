import SwiftUI

/// The primary capture control: a circle that morphs into a rounded square
/// while recording, like the system Voice Memos button.
public struct RecordButton: View {
    private let isRecording: Bool
    private let action: () -> Void

    public init(isRecording: Bool, action: @escaping () -> Void) {
        self.isRecording = isRecording
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(WeeveColor.secondaryLabel.opacity(0.4), lineWidth: 3)
                    .frame(width: 72, height: 72)
                RoundedRectangle(cornerRadius: isRecording ? 8 : 29)
                    .fill(WeeveColor.recording)
                    .frame(
                        width: isRecording ? 30 : 58,
                        height: isRecording ? 30 : 58
                    )
            }
            .animation(.snappy, value: isRecording)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRecording ? "Stop recording" : "Start recording")
    }
}

#Preview {
    @Previewable @State var isRecording = false
    RecordButton(isRecording: isRecording) { isRecording.toggle() }
        .padding()
}
