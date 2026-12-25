import Foundation
import UniformTypeIdentifiers

enum FileKind: UInt8, CaseIterable, Sendable, Codable {
    case video, photo, audio, app, developer, aiModel, archive, document, other
    static let count = 9
}

/// What a folder tells its contents about their kind.
struct KindContext: Sendable, Equatable {
    /// Set inside node_modules, .app and similar: everything below counts as this kind.
    var override: FileKind?
    /// Inside a folder that holds AI models, where a large .bin or a nameless blob is a model.
    var inModels = false
}

/// A lowercased extension of up to 16 bytes in two numbers, so that a lookup needs no String.
/// Holds the last byte lowest. (UInt128 needs macOS 15.)
struct PackedExtension: Hashable, Sendable {
    private var high: UInt64 = 0, low: UInt64 = 0
    static let none = PackedExtension()
    /// Sets the byte that is `place` bytes from the end.
    mutating func set(_ byte: UInt8, at place: Int) {
        if place < 8 { low |= UInt64(byte) << (place * 8) } else { high |= UInt64(byte) << ((place - 8) * 8) }
    }
}

enum KindRules {
    static let largeModelSize: Int64 = 50 << 20

    static func pack(_ ext: String) -> PackedExtension {
        var key = PackedExtension.none
        for (place, byte) in ext.lowercased().utf8.prefix(16).reversed().enumerated() { key.set(byte, at: place) }
        return key
    }

    /// The lowercased extension, or none (".git" has none, like in Finder).
    static func packedExtension(_ name: UnsafeRawBufferPointer) -> PackedExtension {
        var i = name.count - 1
        var key = PackedExtension.none
        while i > 0 {
            var byte = name[i]
            if byte == 0x2E { return key }
            let place = name.count - 1 - i
            if place >= 16 { return .none }
            if byte >= 0x41 && byte <= 0x5A { byte += 0x20 }
            key.set(byte, at: place)
            i -= 1
        }
        return .none
    }

    private static let extensions: [PackedExtension: FileKind] = {
        let groups: [(FileKind, String)] = [
            (.video, "mp4 mov m4v mkv avi webm mpg mpeg mts m2ts ts wmv flv 3gp r3d braw mxf insv vob ogv prproj"),
            (.photo, "jpg jpeg png heic heif gif tif tiff bmp webp raw dng cr2 cr3 nef arw orf rw2 raf psd psb svg ico icns avif jxl exr xcf ai lrcat lrdata"),
            (.audio, "mp3 m4a aac wav aif aiff flac ogg oga opus wma caf alac m4b mid midi"),
            (.app, "exe msi apk ipa dylib"),
            (.developer, "o a swiftmodule swiftdoc pcm dsym class jar pyc wasm swift c h cpp hpp m mm rs go py js jsx tsx java kt rb php sh map"),
            (.aiModel, "safetensors gguf ggml ckpt pth pt onnx mlmodel mlmodelc mlpackage tflite"),
            (.archive, "zip dmg iso pkg xip tar gz tgz bz2 xz zst 7z rar sparseimage aar"),
            (.document, "pdf doc docx xls xlsx ppt pptx pages numbers key txt md rtf csv epub mobi odt html htm json xml"),
        ]
        var table: [PackedExtension: FileKind] = [:]
        for (kind, list) in groups { for ext in list.split(separator: " ") { table[pack(String(ext))] = kind } }
        return table
    }()
    private static let bin = pack("bin")

    static func kind(extension ext: PackedExtension, size: Int64, context: KindContext) -> FileKind {
        let known = ext == .none ? nil : extensions[ext]
        if known == .aiModel, context.override != .app, size >= largeModelSize { return .aiModel }
        if let override = context.override { return override }
        if context.inModels, size >= largeModelSize, ext == .none || ext == bin { return .aiModel }
        return known ?? .other
    }

    private static let packageKinds: [String: FileKind] = [
        "app": .app, "framework": .app, "bundle": .app, "plugin": .app, "appex": .app, "kext": .app, "prefpane": .app,
        "photoslibrary": .photo, "photolibrary": .photo, "aplibrary": .photo, "lrlibrary": .photo, "lrdata": .photo,
        "fcpbundle": .video, "imovielibrary": .video, "tvlibrary": .video, "screenflow": .video,
        "musiclibrary": .audio, "logicx": .audio, "band": .audio,
        "xcarchive": .developer, "xcodeproj": .developer, "xcworkspace": .developer, "playground": .developer,
        "xcresult": .developer, "dsym": .developer, "simruntime": .developer,
        "sparsebundle": .archive, "mlmodelc": .aiModel, "mlpackage": .aiModel,
        "pages": .document, "numbers": .document, "key": .document, "rtfd": .document,
    ]
    private static let developerFolders: Set<String> = [
        "node_modules", ".git", ".build", "deriveddata", "pods", "site-packages", "venv", ".venv",
        ".cargo", ".rustup", ".gradle", ".npm", ".pnpm-store", "homebrew", "cellar", "coresimulator",
    ]
    private static let modelFolders: Set<String> = ["huggingface", "models", ".ollama", ".lmstudio", "lm studio"]

    static func context(forFolder name: String, parentName: String?, isPackage: Bool, in parent: KindContext) -> KindContext {
        var result = parent
        let lower = name.lowercased()
        if modelFolders.contains(lower) { result.inModels = true }
        guard result.override == nil else { return result }
        if isPackage, let kind = packageKinds[pathExtension(lower)] {
            result.override = kind
        } else if developerFolders.contains(lower) || (lower == "developer" && parentName?.lowercased() == "library") {
            result.override = .developer
        }
        return result
    }

    /// The context of a folder that a scan starts from, worked out from every folder above it.
    static func context(forPath path: String) -> KindContext {
        var packages = PackageDetector()
        var context = KindContext()
        var parent: String?
        for part in path.split(separator: "/").map(String.init) {
            context = self.context(forFolder: part, parentName: parent, isPackage: packages.isPackage(part), in: context)
            parent = part
        }
        return context
    }

    static func pathExtension(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return String(name[name.index(after: dot)...])
    }
}

/// Decides whether a folder is shown as one item. One per thread; answers are cached by extension.
struct PackageDetector {
    private var cache: [String: Bool] = [:]
    private static let always: Set<String> = [
        "app", "photoslibrary", "fcpbundle", "bundle", "framework", "xcarchive", "sparsebundle",
        "imovielibrary", "tvlibrary", "musiclibrary", "mlmodelc", "mlpackage", "xcresult", "plugin", "appex", "kext",
    ]

    mutating func isPackage(_ name: String) -> Bool {
        let ext = KindRules.pathExtension(name).lowercased()
        // Version numbers and sentences are not extensions, and would only fill the cache.
        guard !ext.isEmpty, ext.utf8.count <= 24, ext.utf8.allSatisfy({ $0 != 0x20 }),
              ext.utf8.contains(where: { $0 >= 0x61 && $0 <= 0x7A }) else { return false }
        if Self.always.contains(ext) { return true }
        if let known = cache[ext] { return known }
        let answer = UTType(filenameExtension: ext, conformingTo: .directory)?.conforms(to: .package) ?? false
        cache[ext] = answer
        return answer
    }
}
