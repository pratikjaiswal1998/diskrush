import Darwin
import Foundation
import Testing

struct ProtectionTests {
    let rules = ProtectionRules(home: "/Users/me", ownBundle: "/Users/me/Projects/orbs/build/Orbs.app")

    @Test(arguments: [
        "/", "", "relative/path", "/System", "/System/Library/Fonts", "/usr", "/usr/bin/ls", "/usr/local", "/usr/share/x", "/bin", "/bin/ls", "/sbin/x",
        "/private", "/private/var", "/private/var/db", "/private/var/db/x", "/private/var/vm/sleepimage", "/private/etc/hosts", "/private/var/folders",
        "/etc/hosts", "/var/db/x", "/tmp", "/Library", "/Library/Apple", "/Library/Apple/x/y", "/Library/Application Support", "/Users", "/Applications", "/opt",
        "/Volumes", "/Volumes/Backup", "/Users/me", "/Users/Shared", "/Users/other", "/Users/other/Downloads/a.zip",
        "/Users/me/Desktop", "/Users/me/Documents", "/Users/me/Downloads", "/Users/me/Library", "/Users/me/Movies", "/Users/me/Music", "/Users/me/Pictures",
        "/Users/me/Public", "/Users/me/Applications", "/Users/me/.Trash", "/Users/me/.Trash/old.zip",
        "/Users/me/Library/Containers", "/Users/me/Library/Application Support", "/Users/me/Library/Caches", "/Users/me/Library/Mail", "/Users/me/Library/Keychains",
        "/Users/me/Library/Keychains/login.keychain-db", "/Users/me/Library/Mobile Documents/com~apple~CloudDocs",
        "/Users/me/Projects", "/Users/me/Projects/orbs", "/Users/me/Projects/orbs/build/Orbs.app", "/Users/me/Projects/orbs/build/Orbs.app/Contents/x",
        "/Users/me/Pictures/P.photoslibrary/originals", "/Volumes/Disk/P.photoslibrary/originals", "/Users/Shared/P.photoslibrary/database/x",
        // Ways around it:
        "/Users/me/Downloads/../Documents", "/Users/me/Downloads/", "/Users//me/./Documents", "/users/ME/documents", "/SYSTEM/Library",
        "/System/Volumes/Data/Users/me/Documents", "/System/Volumes/Data", "/System/Volumes/Data/System/Library/AssetsV2",
        "/System/Volumes/Data/System/Volumes/Data/Users/me", "/Users/me/x/../../other/f", "/../Users/me", "/Users/me/Movies/a/..", "/Users/me/x\0/y",
    ]) func locked(_ path: String) { #expect(rules.verdict(path: path).level == .locked) }

    @Test(arguments: [
        "/Users/me/Library/Caches/com.app", "/Users/me/Library/Application Support/Thing/data", "/Library/Caches/x", "/Users/me/.cargo", "/Users/me/.npm/_cacache",
        "/opt/homebrew", "/opt/homebrew/Cellar/x", "/usr/local/Cellar", "/Applications/Big.app", "/Applications/Big.app/Contents/Resources",
        "/Users/me/Pictures/P.photoslibrary", "/private/tmp/x", "/var/folders/a/b", "/System/Volumes/Data/opt/homebrew",
    ]) func caution(_ path: String) {
        let verdict = rules.verdict(path: path)
        #expect(verdict.level == .caution && !verdict.reason.isEmpty)
    }

    @Test(arguments: [
        "/Users/me/Downloads/a.zip", "/Users/me/Movies/Film/clip.mov", "/Users/me/Documents/Library/x", "/Users/me/Projects2", "/Users/me/Projects/other",
        "/Users/Shared/game", "/Volumes/Backup/old", "/System/Volumes/Data/Users/me/Downloads/a.zip", "/Users/me/stuff",
    ]) func normal(_ path: String) { #expect(rules.verdict(path: path).level == .normal) }

    @Test(arguments: ["/Volumes/Disk/me", "/private/var/folders/me", "/opt/me"])
    func homeInAnUnusualPlace(_ home: String) {
        let rules = ProtectionRules(home: home, ownBundle: "/Applications/Orbs.app")
        for name in ["", "/Documents", "/Library", "/Library/Caches", "/Library/Keychains/x", "/.Trash/x"] {
            #expect(rules.verdict(path: home + name).level == .locked, "\(home + name)")
        }
        #expect(rules.verdict(path: home + "/Documents/x").level != .locked)
    }

    @Test func factsLock() {
        let path = "/Users/me/Downloads/x"
        for flag in [StatFlag.immutable, StatFlag.restricted, StatFlag.noUnlink] {
            #expect(rules.verdict(path: path, facts: ItemFacts(flags: flag)).level == .locked)
        }
        #expect(rules.verdict(path: path, facts: ItemFacts(isSynthetic: true)).level == .locked)
        #expect(rules.verdict(path: path, facts: ItemFacts(isMountPoint: true)).level == .locked)
        #expect(rules.verdict(path: path, facts: ItemFacts(containsLocked: true)).level == .locked)
        #expect(rules.verdict(path: path, facts: ItemFacts(containsRepository: true)).level == .caution)
        #expect(rules.verdict(path: path, facts: ItemFacts(isDataless: true)).level == .caution)
        #expect(rules.verdict(path: path, facts: ItemFacts(isUnreadable: true)).level == .caution)
        #expect(rules.verdict(path: path, facts: ItemFacts(flags: UInt32(UF_HIDDEN))).level == .normal)
    }

    @Test func lockedContentsLockEveryFolderAbove() {
        let root = Node(name: "/Users/me/a", parent: nil, traits: .directory)
        let b = Node(name: "b", parent: root, traits: .directory), c = Node(name: "c", parent: b, traits: .directory)
        let d = Node(name: "d", parent: root, traits: .directory)
        c.flags = StatFlag.restricted; b.children = [c]; root.children = [b, d]; root.resumTree()
        #expect(root.facts.containsLocked && b.facts.containsLocked && !d.facts.containsLocked)
        c.detach()
        #expect(!root.facts.containsLocked)
    }

    @Test func symlinksCannotReachLockedPlaces() throws {
        let f = try Fixture()
        let own = try f.folder("home/Documents")
        let live = ProtectionRules(home: f.at("home"), ownBundle: "/Applications/Orbs.app")
        #expect(symlink(f.at("home"), f.at("alias")) == 0)
        #expect(symlink(own, f.at("direct")) == 0)
        try f.file("home/stuff/x", 10)
        #expect(live.verdictOnDisk(path: f.at("alias/Documents"), facts: ItemFacts()).level == .locked)
        #expect(live.verdictOnDisk(path: f.at("direct"), facts: ItemFacts()).level == .locked)
        #expect(live.verdictOnDisk(path: f.at("alias/stuff/../Documents"), facts: ItemFacts()).level == .locked)
        #expect(live.verdictOnDisk(path: f.at("alias/stuff"), facts: ItemFacts()).level != .locked)
    }
}
