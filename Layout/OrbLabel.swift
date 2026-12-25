import Foundation

/// Decides what an orb's label says when the whole name doesn't fit. Measuring is passed in, so that the
/// rules can be tested without fonts.
enum OrbLabel {
    enum Style {
        case file
        /// Apps, libraries and other packages: the extension says nothing a person needs.
        case package
        case folder
        case rest(count: Int)
    }

    /// One or two lines, or none when only the size should be shown.
    static func lines(_ name: String, _ style: Style, width: Double, twoLines: Bool, measure: (String) -> Double) -> [String] {
        func fits(_ text: String) -> Bool { measure(text) <= width }
        if case .rest(let count) = style {
            if fits(name) { return [name] }
            let short = "+" + count.formatted()
            return fits(short) ? [short] : []
        }
        let (stem, ext) = split(name)
        let isPackage = if case .package = style { true } else { false }
        let isFile = if case .file = style { true } else { false }
        let full = isPackage ? stem : name
        if fits(full) { return [full] }
        if twoLines, let pair = balanced(full, fits: fits, measure: measure) { return pair }

        if isFile, !ext.isEmpty {
            // Middle of the stem, as long as most of it is still there to recognise.
            let letters = Array(stem)
            var keep = letters.count - 1
            while keep >= 4, Double(keep) >= Double(letters.count) * 0.6 {
                let tail = keep / 3
                let short = head(letters.prefix(keep - tail)) + "…" + String(letters.suffix(tail).drop { !$0.isLetter && !$0.isNumber }) + "." + ext
                if fits(short) { return [short] }
                keep -= 1
            }
        }
        // The end, without the extension: the colour already tells the kind.
        let letters = Array(isFile ? stem : full)
        var keep = letters.count
        while keep >= 4 {
            let start = keep == letters.count ? String(letters) : head(letters.prefix(keep))
            let short = keep == letters.count ? start : start + "…"
            if start.count >= 4 || keep == letters.count, fits(short) { return [short] }
            keep -= 1
        }
        return []
    }

    /// The start of a name, without dashes, dots or spaces right before the "…".
    private static func head(_ letters: ArraySlice<Character>) -> String {
        String(letters.prefix((letters.lastIndex { $0.isLetter || $0.isNumber || $0 == ")" || $0 == "]" } ?? letters.startIndex - 1) + 1 - letters.startIndex))
    }

    /// ".zshrc" is all stem, like in Finder.
    static func split(_ name: String) -> (stem: String, ext: String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex, name.index(after: dot) != name.endIndex else { return (name, "") }
        let ext = name[name.index(after: dot)...]
        guard ext.count <= 14, !ext.contains(" ") else { return (name, "") }
        return (String(name[..<dot]), String(ext))
    }

    /// Breaks at the space that makes the two lines most alike.
    private static func balanced(_ text: String, fits: (String) -> Bool, measure: (String) -> Double) -> [String]? {
        let words = text.split(separator: " ").map(String.init)
        guard words.count > 1 else { return nil }
        var best: (lines: [String], width: Double)?
        for cut in 1..<words.count {
            let lines = [words[..<cut].joined(separator: " "), words[cut...].joined(separator: " ")]
            guard lines.allSatisfy(fits) else { continue }
            let widest = lines.map(measure).max()!
            if widest < best?.width ?? .infinity { best = (lines, widest) }
        }
        return best?.lines
    }
}
