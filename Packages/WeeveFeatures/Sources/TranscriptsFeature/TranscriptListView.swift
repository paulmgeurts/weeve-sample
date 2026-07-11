import SwiftUI
import WeeveAI
import WeeveCore
import WeeveDesignSystem

/// Library of all transcripts — recorded on this device or synced from the
/// Mac app. The source badge tells them apart.
public struct TranscriptListView: View {
    @State private var viewModel: TranscriptListViewModel
    @State private var router = TranscriptsRouter()
    @State private var isRefreshing = false
    @State private var isConfirmingAccountChange = false
    @State private var isRebindingAccount = false

    private let store: any TranscriptStore
    private let summarizer: any Summarizer
    /// App-provided hook that runs before the local reload on
    /// pull-to-refresh — the app wires `CloudKitTranscriptSync.syncNow()`
    /// here without the feature knowing sync exists.
    private let onRefresh: (@Sendable () async -> Void)?
    /// Explicit account migration hook. The feature owns confirmation UI;
    /// the app remains responsible for the CloudKit operation.
    private let onUseCurrentICloudAccount: (@Sendable () async -> Void)?
    /// Live sync activity, driven by the app's sync engine.
    private let syncStatus: SyncStatus?

    public init(
        store: any TranscriptStore,
        summarizer: any Summarizer,
        onRefresh: (@Sendable () async -> Void)? = nil,
        onUseCurrentICloudAccount: (@Sendable () async -> Void)? = nil,
        syncStatus: SyncStatus? = nil
    ) {
        self.store = store
        self.summarizer = summarizer
        self.onRefresh = onRefresh
        self.onUseCurrentICloudAccount = onUseCurrentICloudAccount
        self.syncStatus = syncStatus
        _viewModel = State(initialValue: TranscriptListViewModel(store: store))
    }

    public var body: some View {
        NavigationStack(path: $router.path) {
            content
                .navigationTitle("Library")
                .toolbar {
                    ToolbarItem {
                        refreshButton
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    syncStatusBar
                }
                .navigationDestination(for: TranscriptsRoute.self) { route in
                    switch route {
                    case .detail(let id):
                        TranscriptDetailView(transcriptID: id, store: store, summarizer: summarizer)
                    }
                }
        }
        .environment(router)
        .task { await viewModel.startObserving() }
        .confirmationDialog(
            "Use the current iCloud account?",
            isPresented: $isConfirmingAccountChange,
            titleVisibility: .visible
        ) {
            Button("Use Current iCloud Account", role: .destructive) {
                Task { await rebindAccount() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your local library and this iCloud account's library will be merged using the newest transcript version. Changes can affect both sides and cannot be undone automatically.")
        }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.transcripts.isEmpty {
            ContentUnavailableView(
                "No transcripts yet",
                systemImage: "text.bubble",
                description: Text("Recordings from this device and your Mac appear here once captured.")
            )
        } else {
            List {
                ForEach(viewModel.transcripts) { transcript in
                    Button {
                        router.showDetail(for: transcript.id)
                    } label: {
                        TranscriptRow(transcript: transcript)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { indexSet in
                    let ids = indexSet.map { viewModel.transcripts[$0].id }
                    Task {
                        for id in ids {
                            await viewModel.delete(id)
                        }
                    }
                }
            }
            .refreshable { await refresh() }
        }
    }

    /// Persistent, honest activity readout: spins while the engine fetches
    /// or sends (push-triggered syncs included), and shows when data was
    /// last exchanged with the server.
    @ViewBuilder
    private var syncStatusBar: some View {
        if let syncStatus {
            HStack(spacing: WeeveSpacing.small) {
                if isRebindingAccount {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Changing iCloud account…")
                } else if syncStatus.isLocalOnly {
                    Image(systemName: "icloud.slash")
                        .accessibilityHidden(true)
                    Text("Local only: sign in to iCloud to sync")
                } else if let blockReason = syncStatus.blockReason {
                    Image(systemName: "exclamationmark.icloud")
                        .accessibilityHidden(true)
                    switch blockReason {
                    case .iCloudAccountChanged:
                        Text("Sync paused: confirm iCloud account")
                        if onUseCurrentICloudAccount != nil {
                            Button("Use This Account") {
                                isConfirmingAccountChange = true
                            }
                            .buttonStyle(.borderless)
                        }
                    case .cloudKitUnavailable:
                        Text("Sync paused: CloudKit unavailable")
                    }
                } else if syncStatus.isSyncing {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Syncing…")
                } else if let lastSyncedAt = syncStatus.lastSyncedAt {
                    Text("Updated \(lastSyncedAt, format: .dateTime.hour().minute().second())")
                } else {
                    Text("Waiting for first sync")
                }
            }
            .font(.caption2)
            .foregroundStyle(WeeveColor.secondaryLabel)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(.bar)
        }
    }

    /// Manual refresh — the only refresh affordance on macOS, where
    /// `.refreshable` has no pull gesture.
    @ViewBuilder
    private var refreshButton: some View {
        if isRefreshing || syncStatus?.isSyncing == true {
            ProgressView()
                .controlSize(.small)
        } else {
            Button("Refresh", systemImage: "arrow.clockwise") {
                Task { await refresh() }
            }
            .keyboardShortcut("r", modifiers: .command)
        }
    }

    private func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await onRefresh?()
        await viewModel.reload()
    }

    private func rebindAccount() async {
        isRebindingAccount = true
        defer { isRebindingAccount = false }
        await onUseCurrentICloudAccount?()
        await viewModel.reload()
    }
}

struct TranscriptRow: View {
    let transcript: Transcript

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(transcript.title)
                .font(WeeveTypography.sectionTitle)
            HStack(spacing: WeeveSpacing.small) {
                Badge(
                    type: transcript.source.badgeType,
                    transcript.source.displayName,
                    systemImage: transcript.source.symbolName
                )
                Text(transcript.createdAt, format: .dateTime.day().month().hour().minute())
                    .font(WeeveTypography.timestamp)
                Text(Duration.seconds(transcript.duration), format: .time(pattern: .minuteSecond))
                    .font(WeeveTypography.timestamp)
            }
            .foregroundStyle(WeeveColor.secondaryLabel)
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    TranscriptListView(
        store: InMemoryTranscriptStore(transcripts: Transcript.previewSet),
        summarizer: MockSummarizer()
    )
}
