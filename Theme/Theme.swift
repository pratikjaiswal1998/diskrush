import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

enum Theme {
    static let base = Color(hex: 0x1E1E1C)
    static let stage = Color(hex: 0x2B2A26)
    static let panel = Color(hex: 0x272724)
    static let raised = Color(hex: 0x2F2F2B)
    static let text = Color(hex: 0xEDE6D8)
    static let sand = Color(hex: 0xD8CBB3)
    static let muted = Color(hex: 0xA79E8C)
    /// Only for the main button and for selection.
    static let accent = Color(hex: 0x2F6BFF)
    static let hairline = sand.opacity(0.10)
    static let hairlineStrong = sand.opacity(0.14)

    /// A big headline with one word in New York italic: `headline("See what's", accent: "heavy")`.
    static func headline(_ text: String, accent: String, after: String = "", size: CGFloat) -> Text {
        let plain = Font.system(size: size, weight: .bold)
        let word = Text(accent).font(.system(size: size, weight: .regular, design: .serif).italic()).foregroundStyle(sand)
        return Text("\(Text(text + " ").font(plain))\(word)\(Text(after.isEmpty ? "" : "\u{200A} " + after).font(plain))").tracking(-size * 0.022)
    }
}

extension FileKind {
    /// Checked for colour-blind separation on the base colour. Don't change one alone.
    var hex: UInt32 {
        switch self {
        case .video: 0xD63A00
        case .photo: 0xF15EB2
        case .app: 0x35A7EA
        case .developer: 0x0B8F6C
        case .aiModel: 0x9B45D6
        case .archive: 0xBF980B
        case .audio, .document, .other: 0x8F897C
        }
    }
    var color: Color { Color(hex: hex) }

    /// Audio, documents and the rest share the stone colour, and so share a legend entry.
    var legendKind: FileKind { self == .audio || self == .document ? .other : self }

    var title: String {
        switch self {
        case .video: "Video"
        case .photo: "Photos"
        case .audio: "Audio"
        case .app: "Apps"
        case .developer: "Developer"
        case .aiModel: "AI models"
        case .archive: "Archives"
        case .document: "Documents"
        case .other: "Everything else"
        }
    }
}

enum Motion {
    static let zoom = Animation.spring(duration: 0.42, bounce: 0.12)
    static let settle = Animation.spring(duration: 0.32, bounce: 0.1)
    static let hover = Animation.easeOut(duration: 0.12)
    /// What everything becomes under Reduce Motion.
    static let reduced = Animation.easeInOut(duration: 0.15)
}
