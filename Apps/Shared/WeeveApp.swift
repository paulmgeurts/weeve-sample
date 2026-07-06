import SwiftUI
import WeeveCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Registers with APNs so CloudKit change pushes reach this process.
/// CKSyncEngine creates and listens to the database subscription, but push
/// delivery still requires the app itself to register — without this, sync
/// falls back to launch fetches and slow opportunistic polling. Silent
/// CloudKit pushes need no user-facing notification permission.
@MainActor
private final class AppDelegate: NSObject {}

#if os(iOS)
extension AppDelegate: UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Log.sync.info("APNs registration succeeded")
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Log.sync.error("APNs registration failed: \(error) — live push sync unavailable, falling back to periodic fetch")
    }
}
#else
extension AppDelegate: NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.registerForRemoteNotifications()
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Log.sync.info("APNs registration succeeded")
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Log.sync.error("APNs registration failed: \(error) — live push sync unavailable, falling back to periodic fetch")
    }
}
#endif

@main
struct WeeveApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #else
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @State private var dependencies = AppDependencies()

    var body: some Scene {
        WindowGroup {
            RootView(dependencies: dependencies)
                .task { await dependencies.startSyncIfAvailable() }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                // Catch up on anything a dropped push missed.
                Task { await dependencies.syncNow() }
            case .background:
                // Flush pending uploads before iOS suspends the app — a
                // recording made just before locking the phone must not
                // wait for the next foreground session.
                Task { await dependencies.flushPendingChanges() }
            default:
                break
            }
        }
    }
}
