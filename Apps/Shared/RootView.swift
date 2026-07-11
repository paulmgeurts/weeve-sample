import CaptureFeature
import SwiftUI
import TranscriptsFeature

/// Platform shell around the shared features: tab bar on iOS, sidebar
/// split view on macOS. The features themselves are identical.
struct RootView: View {
    let dependencies: AppDependencies

    #if os(macOS)
    private enum SidebarItem: Hashable {
        case record
        case library
    }

    @State private var selection: SidebarItem? = .record

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("Record", systemImage: "waveform")
                    .tag(SidebarItem.record)
                Label("Library", systemImage: "text.bubble")
                    .tag(SidebarItem.library)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            switch selection {
            case .record, .none:
                CaptureView(
                    transcriber: dependencies.transcriber,
                    store: dependencies.store
                )
            case .library:
                TranscriptListView(
                    store: dependencies.store,
                    summarizer: dependencies.summarizer,
                    onRefresh: { [dependencies] in await dependencies.syncNow() },
                    onUseCurrentICloudAccount: { [dependencies] in
                        await dependencies.useCurrentICloudAccount()
                    },
                    syncStatus: dependencies.syncStatus
                )
            }
        }
        .frame(minWidth: 720, minHeight: 460)
    }
    #else
    var body: some View {
        TabView {
            Tab("Record", systemImage: "waveform") {
                NavigationStack {
                    CaptureView(
                        transcriber: dependencies.transcriber,
                        store: dependencies.store
                    )
                }
            }
            Tab("Library", systemImage: "text.bubble") {
                TranscriptListView(
                    store: dependencies.store,
                    summarizer: dependencies.summarizer,
                    onRefresh: { [dependencies] in await dependencies.syncNow() },
                    onUseCurrentICloudAccount: { [dependencies] in
                        await dependencies.useCurrentICloudAccount()
                    },
                    syncStatus: dependencies.syncStatus
                )
            }
        }
    }
    #endif
}
