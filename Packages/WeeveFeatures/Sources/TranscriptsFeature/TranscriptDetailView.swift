import SwiftUI
import WeeveAI
import WeeveCore
import WeeveDesignSystem

public struct TranscriptDetailView: View {
    @State private var viewModel: TranscriptDetailViewModel
    @State private var summaryRequestID = 0

    public init(transcriptID: Transcript.ID, store: any TranscriptStore, summarizer: any Summarizer) {
        _viewModel = State(initialValue: TranscriptDetailViewModel(
            transcriptID: transcriptID,
            store: store,
            summarizer: summarizer
        ))
    }

    public var body: some View {
        Group {
            if let transcript = viewModel.transcript {
                loadedContent(for: transcript)
            } else {
                ProgressView()
            }
        }
        .task { await viewModel.load() }
        .task(id: summaryRequestID) {
            guard summaryRequestID > 0 else { return }
            await viewModel.summarize()
        }
    }

    private func loadedContent(for transcript: Transcript) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: WeeveSpacing.large) {
                header(for: transcript)
                summarySection(for: transcript)
                segmentsSection(for: transcript)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(WeeveSpacing.medium)
        }
        .navigationTitle(transcript.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func header(for transcript: Transcript) -> some View {
        HStack(spacing: WeeveSpacing.small) {
            Badge(
                type: transcript.source.badgeType,
                transcript.source.displayName,
                systemImage: transcript.source.symbolName
            )
            Text(transcript.createdAt, format: .dateTime.day().month().year().hour().minute())
                .font(WeeveTypography.timestamp)
            Text(Duration.seconds(transcript.duration), format: .time(pattern: .minuteSecond))
                .font(WeeveTypography.timestamp)
        }
        .foregroundStyle(WeeveColor.secondaryLabel)
    }

    @ViewBuilder
    private func summarySection(for transcript: Transcript) -> some View {
        VStack(alignment: .leading, spacing: WeeveSpacing.small) {
            Text("Summary")
                .font(WeeveTypography.sectionTitle)

            if let summary = transcript.summary {
                Text(summary.overview)
                    .font(WeeveTypography.transcriptBody)
                ForEach(summary.actionItems, id: \.self) { item in
                    Label(item, systemImage: "checkmark.circle")
                        .font(.callout)
                }
            } else if viewModel.isSummarizing {
                ProgressView("Summarizing…")
            } else {
                Button("Summarize with AI", systemImage: "sparkles") {
                    summaryRequestID += 1
                }
                .buttonStyle(.borderedProminent)
                .tint(WeeveColor.accent)
            }

            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(WeeveColor.recording)
            }
        }
    }

    private func segmentsSection(for transcript: Transcript) -> some View {
        VStack(alignment: .leading, spacing: WeeveSpacing.medium) {
            Text("Transcript")
                .font(WeeveTypography.sectionTitle)

            ForEach(transcript.segments) { segment in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Duration.seconds(segment.startTime), format: .time(pattern: .minuteSecond))
                        .font(WeeveTypography.timestamp)
                        .foregroundStyle(WeeveColor.secondaryLabel)
                    Text(segment.text)
                        .font(WeeveTypography.transcriptBody)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

#Preview {
    let transcript = Transcript.fixture()
    NavigationStack {
        TranscriptDetailView(
            transcriptID: transcript.id,
            store: InMemoryTranscriptStore(transcripts: [transcript]),
            summarizer: MockSummarizer()
        )
    }
}
