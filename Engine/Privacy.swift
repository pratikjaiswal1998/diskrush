import Darwin
import Foundation

/// Folders macOS guards with a permission question of their own. Without Full Disk Access a scan leaves
/// them alone and counts them as unreadable, so that it doesn't set off a pile of questions.
struct PrivacyPaths: Sendable {
    static let none = PrivacyPaths(paths: [], photoLibraries: false)

    private let paths: Set<String>
    private let photoLibraries: Bool

    private init(paths: Set<String>, photoLibraries: Bool) {
        self.paths = paths
        self.photoLibraries = photoLibraries
    }

    static func guarded(home: String) -> PrivacyPaths {
        var home = home
        while home.count > 1, home.hasSuffix("/") { home.removeLast() }
        let library = [
            "Containers", "Group Containers", "Daemon Containers", "Mail", "Messages", "Safari", "HomeKit", "Calendars", "Reminders",
            "Application Support/AddressBook", "Application Support/CallHistoryDB", "Mobile Documents", "CloudStorage",
        ].map { "/Library/" + $0 }
        let all = (library + ["/Music/Music", "/Music/iTunes", "/Movies/TV", "/.Trash"]).map { home + $0 }
        return PrivacyPaths(paths: Set(all + all.map { PathMapper.dataVolume + $0 }), photoLibraries: true)
    }

    func contains(_ path: String) -> Bool {
        if paths.contains(path) { return true }
        return photoLibraries && path.lowercased().hasSuffix(".photoslibrary")
    }
}

enum FullDiskAccess {
    /// True when macOS lets this process open a file that only Full Disk Access unlocks. Never asks the
    /// person anything, and reads nothing from the file.
    static var isGranted: Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }
}
