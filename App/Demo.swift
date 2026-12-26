#if DEBUG
import SwiftUI

/// A made-up Mac for pictures and for trying the interface without a scan.
enum Demo {
    /// With Full Disk Access nearly everything can be counted; without it 43 GB can't.
    nonisolated(unsafe) static var hasFullAccess = true
    static var usage: VolumeUsage {
        let used: Int64 = hasFullAccess ? 349_300_000_000 : 390_000_000_000
        return VolumeUsage(containerTotal: 994_600_000_000, containerFree: 994_600_000_000 - 38_300_000_000 - used, volumeUsed: used)
    }

    private indirect enum Entry { case file(String, Double), folder(String, [Entry]) }

    static func result() -> ScanResult {
        let home: [Entry] = [
            .folder("Movies", [
                .folder("Coast Trip", [.file("A001_drone.mov", 21.4), .file("A002_harbour.mov", 14.2), .file("A003_sunset.mov", 9.8), .file("B001_interview.mov", 6.1), .file("music.wav", 0.9), .file("Coast Trip.prproj", 0.12)]),
                .folder("Exports", [.file("coast-final-4k.mp4", 8.8), .file("coast-final-hd.mp4", 2.6), .file("teaser.mp4", 1.4), .file("teaser-square.mp4", 0.9)]),
                .file("Screen Recording.mov", 5.2), .file("Birthday.fcpbundle", 11.3), .file("old-project.zip", 3.4), .file("poster.psd", 0.8),
            ]),
            .folder("Library", [
                .folder("Developer", [.folder("Xcode", [.file("DerivedData.bin", 18.6), .file("Archives.bin", 7.2)]), .file("CoreSimulator.bin", 24.1)]),
                .folder("Caches", [.file("Browser.cache", 3.8), .file("Homebrew.tar", 2.1), .file("Player.cache", 1.6)]),
                .folder("Application Support", [.file("Chat.db", 4.4), .file("Editor.db", 1.9), .file("Backup.zip", 9.7)]),
            ]),
            .folder("Models", [.file("vision-large.safetensors", 27.4), .file("chat-14b.gguf", 15.8), .file("speech.pt", 3.1), .file("embed.onnx", 1.2)]),
            .folder("Pictures", [.file("Photos Library.photoslibrary", 48.2), .folder("Raw", [.file("harbour.dng", 1.8), .file("portrait.cr3", 1.2), .file("contact-sheet.tif", 0.7)])]),
            .folder("Downloads", [.file("installer.dmg", 6.3), .file("dataset.zip", 5.4), .file("webinar.mp4", 2.2), .file("manual.pdf", 0.3), .file("fonts.zip", 0.2)]),
            .folder("Projects", [.folder("website", [.folder("node_modules", [.file("lib.js", 1.9)]), .file("hero.mov", 0.8)]), .folder("game", [.file("assets.zip", 4.1), .file("build.o", 2.7)])]),
            .folder("Documents", [.file("Thesis.pdf", 0.4), .file("Archive 2024.zip", 2.9), .file("Scans.pdf", 1.1)]),
            .folder("Music", [.file("Mix session.logicx", 6.6), .file("Live set.wav", 2.4)]),
        ]
        let tree: [Entry] = [
            .folder("Users", [.folder("demo", home)]),
            .folder("Applications", [.file("Xcode.app", 13.2), .file("Final Cut Pro.app", 6.9), .file("Logic Pro.app", 4.8), .file("Blender.app", 1.7), .file("Figma.app", 0.6), .file("Slack.app", 0.5)]),
            .folder("Library", [.folder("Audio", [.file("Loops.caf", 9.1)]), .file("Printers.bundle", 1.1)]),
            .folder("opt", [.folder("homebrew", [.file("Cellar.o", 8.3)])]),
            .folder("private", [.file("logs.txt", 2.4)]),
        ]
        let root = Node(name: PathMapper.dataVolume, parent: nil, traits: .directory)
        var next: UInt64 = 1
        func add(_ entries: [Entry], to parent: Node, _ context: KindContext) {
            for entry in entries {
                next += 1
                switch entry {
                case .folder(let name, let inside):
                    let node = Node(name: name, parent: parent, traits: .directory)
                    node.modified = 1_790_000_000 - Int64(next) * 700_000
                    node.smallCount = 40 + Int(next) * 13; node.smallAllocated = 60_000_000; node.smallLogical = 60_000_000
                    node.smallKindBytes[Int(FileKind.other.rawValue)] = 60_000_000
                    parent.children.append(node)
                    add(inside, to: node, KindRules.context(forFolder: name, parentName: parent.name, isPackage: false, in: context))
                case .file(let name, let gigabytes):
                    var packages = PackageDetector()
                    let isPackage = packages.isPackage(name), size = Int64(gigabytes * 1e9)
                    let inner = KindRules.context(forFolder: name, parentName: nil, isPackage: isPackage, in: context)
                    let kind = KindRules.kind(extension: isPackage ? .none : KindRules.pack(KindRules.pathExtension(name)), size: size, context: isPackage ? inner : context)
                    let node = Node(name: name, parent: parent, traits: isPackage ? [.directory, .package] : [])
                    node.modified = 1_790_000_000 - Int64(next) * 700_000
                    node.fileID = next
                    if isPackage { node.smallCount = 1; node.smallAllocated = size; node.smallLogical = size; node.smallKindBytes[Int(kind.rawValue)] = size }
                    else { node.allocated = size; node.logical = size; node.fileCount = 1; node.kindBytes[Int(kind.rawValue)] = size }
                    parent.children.append(node)
                }
            }
        }
        add(tree, to: root, KindContext())
        root.resumTree()
        DiskScanner.setSynthetic(in: root, usage: usage)
        var result = ScanResult(root: root, progress: ScanProgress())
        result.usage = usage
        return result
    }

    /// Apps for the Apps section and the files they left behind. Only paths: nothing is read or moved.
    static func apps(home: String) -> AppsDemo {
        let library = home + "/Library"
        // Name, identifier, version, gigabytes, days since it was opened, and whether it came from the App Store.
        let list: [(String, String, String, Double, Int, Bool)] = [
            ("Level Builder", "com.example.levelbuilder", "4.2.1", 1.7, 220, false),
            ("Team Chat", "com.example.teamchat", "4.41", 0.52, 1, false),
            ("Sketchpad", "com.example.sketchpad", "3.2", 0.61, 95, false),
            ("Cutting Room", "com.example.cuttingroom", "11.0", 6.9, 40, true),
            ("Studio Keys", "com.example.studiokeys", "11.1", 4.8, 400, true),
            ("Page Turner", "com.example.pageturner", "2.5", 0.42, 3, false),
            ("Radio Box", "com.example.radiobox", "1.2.48", 0.38, 12, false),
            ("Photo Bench", "com.example.photobench", "3.0.21", 0.19, 610, false),
            ("Code Desk", "com.example.codedesk", "16.2", 13.2, 2, true),
            ("Meeting Room", "com.example.meetingroom", "6.3.1", 0.31, 150, false),
        ]
        var demo = AppsDemo(running: ["/Applications/Team Chat.app"])
        var next: UInt64 = 0
        func file(_ path: String, _ group: RelatedGroup, _ megabytes: Double, note: String = "", admin: Bool = false) -> RelatedFile {
            next += 1
            return RelatedFile(path: path, group: group, key: FileKey(device: 1, fileID: 10_000 + next), facts: ItemFacts(), size: Int64(megabytes * 1e6),
                               ticked: note.isEmpty && !admin, note: admin ? "Needs an administrator." : note, needsAdministrator: admin)
        }
        for (index, entry) in list.enumerated() {
            let (name, id, version, gigabytes, days, store) = entry
            let path = "/Applications/\(name).app"
            demo.installed.append(InstalledApp(path: path, bundleID: id, version: version, key: FileKey(device: 1, fileID: UInt64(index + 1)), needsAdministrator: store))
            demo.sizes[path] = Int64(gigabytes * 1e9)
            demo.opened[path] = Date.now.addingTimeInterval(-Double(days) * 86_400)
            let files = name == "Sketchpad" ? [
                file(library + "/Application Support/Sketchpad", .appData, 412, note: "Matched by name only."),
                file(library + "/Preferences/com.example.sketchpad.plist", .settings, 0.02),
                file(library + "/Caches/com.example.sketchpad", .caches, 318),
                file(library + "/HTTPStorages/com.example.sketchpad", .webData, 2.4),
                file(library + "/Saved Application State/com.example.sketchpad.savedState", .savedState, 0.1),
                file(library + "/Logs/Sketchpad", .logs, 6.2, note: "Matched by name only."),
                file(library + "/LaunchAgents/com.example.sketchpad.agent.plist", .background, 0.004),
                file("/Library/PrivilegedHelperTools/com.example.sketchpad.helper", .background, 1.1, admin: true),
            ] : [
                file(library + "/Preferences/\(id).plist", .settings, 0.03),
                file(library + "/Caches/\(id)", .caches, gigabytes * 60),
                file(library + "/Saved Application State/\(id).savedState", .savedState, 0.08),
            ]
            demo.related[path] = RelatedReport(files: files, needsFullDiskAccess: !hasFullAccess)
        }
        return demo
    }

    static func progress(_ result: ScanResult, share: Double) -> ScanProgress {
        let finds = BiggestQuery(limit: 28, minimumSize: 1).run(on: result.root).map { Find(node: $0, size: $0.allocated, kind: $0.dominantKind) }
        return ScanProgress(bytes: Int64(Double(usage.volumeUsed) * share), files: 812_406, folders: 96_120, unreadable: 0, fraction: share,
                            currentFolder: "/Users/demo/Library/Developer/Xcode/DerivedData", finds: finds, elapsed: 1.6)
    }
}

/// Icons for the made-up apps: a rounded square with the margin that macOS icons have, and the first letter.
struct DemoIcon: View {
    let name: String
    let size: CGFloat
    private static let kinds: [String: FileKind] = [
        "Code Desk": .developer, "Cutting Room": .video, "Studio Keys": .photo, "Level Builder": .archive, "Sketchpad": .aiModel,
        "Team Chat": .app, "Page Turner": .developer, "Radio Box": .video, "Meeting Room": .app, "Photo Bench": .photo,
    ]
    var body: some View {
        let color = (Self.kinds[name] ?? .other).color, side = size * 0.805
        RoundedRectangle(cornerRadius: side * 0.225, style: .continuous).fill(color)
            .overlay(RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                .fill(LinearGradient(colors: [.white.opacity(0.32), .clear, .black.opacity(0.2)], startPoint: .top, endPoint: .bottom)))
            .overlay(Text(name.prefix(1)).font(.system(size: side * 0.62, design: .serif).italic()).foregroundStyle(.white))
            .frame(width: side, height: side).frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
#endif
