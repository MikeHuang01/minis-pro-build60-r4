import Foundation

/// The app's data directories.
///
/// Upstream OpenMinis routes these through a small ObjC shim
/// (MinisAppDirectories.m) so an Objective-C caller can ask for the same
/// paths, and so the macOS app can use one data root outside the user's own
/// ~/Documents. This fork is iOS-only and already calls
/// `FileManager.default.urls(for:in:)` everywhere, so the shim is folded into
/// Swift here: the URLs are exactly the ones the app sandbox reports, which is
/// what the rest of this fork assumes.
enum AppDirectories {
    /// iOS `.documentDirectory`.
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// iOS `.libraryDirectory`.
    static var library: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    }

    /// iOS `.applicationSupportDirectory`.
    static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// iOS `.cachesDirectory`.
    static var caches: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    /// `NSHomeDirectory()` (the sandbox root).
    static var home: String { NSHomeDirectory() }

    /// The App Group container (`group.com.openminis.app`).
    static func appGroupContainer(_ groupID: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }
}
