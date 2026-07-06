import OSLog

/// Shared log categories. Extend this with a reusable category instead of
/// creating file-local `Logger` instances.
public enum Log {
    private static let subsystem = "app.weeve.companion"

    public static let store = Logger(subsystem: subsystem, category: "store")
    public static let sync = Logger(subsystem: subsystem, category: "sync")
    public static let capture = Logger(subsystem: subsystem, category: "capture")
    public static let ai = Logger(subsystem: subsystem, category: "ai")
}
