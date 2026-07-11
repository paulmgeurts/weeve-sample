import SwiftUI
import WeeveAI
import WeeveCore
import WeeveDesignSystem

public struct CaptureView: View {
    @State private var viewModel: CaptureViewModel

    public init(transcriber: any LiveTranscriber, store: any TranscriptStore) {
        _viewModel = State(initialValue: CaptureViewModel(transcriber: transcriber, store: store))
    }

    public var body: some View {
        VStack(spacing: WeeveSpacing.large) {
            transcriptionFeed

            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(WeeveColor.recording)
            }

            VStack(spacing: WeeveSpacing.small) {
                if viewModel.isStarting {
                    ProgressView("Starting transcription…")
                        .controlSize(.small)
                }
                if case .recording(let startedAt) = viewModel.state {
                    ElapsedTimeText(since: startedAt)
                }
                RecordButton(isRecording: viewModel.isRecording || viewModel.isStarting) {
                    Task { await viewModel.toggleRecording() }
                }
            }
            .padding(.bottom, WeeveSpacing.large)
        }
        .navigationTitle("Record")
    }

    @ViewBuilder
    private var transcriptionFeed: some View {
        if viewModel.liveSegments.isEmpty, viewModel.volatileText.isEmpty {
            ContentUnavailableView(
                "Ready to record",
                systemImage: "waveform",
                description: Text("Tap the button and start talking. The transcription appears live and syncs to your Mac.")
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: WeeveSpacing.medium) {
                    ForEach(viewModel.liveSegments) { segment in
                        Text(segment.text)
                            .font(WeeveTypography.transcriptBody)
                    }
                    if !viewModel.volatileText.isEmpty {
                        Text(viewModel.volatileText)
                            .font(WeeveTypography.transcriptBody)
                            .foregroundStyle(WeeveColor.secondaryLabel)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(WeeveSpacing.medium)
            }
            .defaultScrollAnchor(.bottom)
        }
    }
}

private struct ElapsedTimeText: View {
    let since: Date

    var body: some View {
        Text(since, style: .timer)
            .font(WeeveTypography.timestamp)
            .foregroundStyle(WeeveColor.recording)
    }
}

#Preview {
    NavigationStack {
        CaptureView(
            transcriber: MockLiveTranscriber(),
            store: InMemoryTranscriptStore()
        )
    }
}
