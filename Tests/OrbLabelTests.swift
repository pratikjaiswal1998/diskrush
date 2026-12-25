import Testing

struct OrbLabelTests {
    /// Every letter is one wide.
    private func label(_ name: String, _ style: OrbLabel.Style, _ width: Double, two: Bool = false) -> [String] {
        OrbLabel.lines(name, style, width: width, twoLines: two) { Double($0.count) }
    }

    @Test func packagesLoseTheirExtension() {
        #expect(label("Photos Library.photoslibrary", .package, 14) == ["Photos Library"])
        #expect(label("Xcode.app", .package, 5) == ["Xcode"])
        #expect(label("Final Cut Pro.app", .package, 9, two: true) == ["Final Cut", "Pro"] || label("Final Cut Pro.app", .package, 9, two: true) == ["Final", "Cut Pro"])
    }
    @Test func filesKeepTheirExtensionWhileMostOfTheNameFits() {
        #expect(label("a.mov", .file, 5) == ["a.mov"])
        #expect(label("A002_harbour.mov", .file, 14) == ["A002_ha…ur.mov"] || label("A002_harbour.mov", .file, 14)[0].hasSuffix(".mov"))
        #expect(label("teaser-square.mp4", .file, 7) == ["teaser…"])
    }
    @Test func hopelessNamesShowNothing() {
        #expect(label("webinar.mp4", .file, 4).isEmpty)
        #expect(label("Applications", .folder, 4).isEmpty)
    }
    @Test func neverTwoDotsOrFragments() {
        for name in ["teaser.mp4", "webinar.mp4", "Photos Library.photoslibrary", "archive.tar.gz", ".zsh_history", "Adobe Premiere Pro 2027.app", "日本語の名前.mov"] {
            for width in 1...30 {
                for style in [OrbLabel.Style.file, .package, .folder] {
                    for line in label(name, style, Double(width), two: width % 2 == 0) {
                        #expect(line.count <= width && !line.contains("….") && !line.contains(".…") && line != "…")
                    }
                }
            }
        }
    }
    @Test func rollup() {
        #expect(label("92 smaller items", .rest(count: 92), 16) == ["92 smaller items"])
        #expect(label("92 smaller items", .rest(count: 92), 8) == ["+92"])
        #expect(label("92 smaller items", .rest(count: 92), 2).isEmpty)
    }
    @Test func twoLines() {
        #expect(label("Hidden or not readable", .folder, 13, two: true) == ["Hidden or", "not readable"])
        #expect(label("Hidden or not readable", .folder, 13).count == 1)
    }
    @Test func hiddenFilesAndOddExtensions() {
        #expect(OrbLabel.split(".zshrc") == (".zshrc", ""))
        #expect(OrbLabel.split("v1. final cut") == ("v1. final cut", ""))
        #expect(OrbLabel.split("a.tar.gz") == ("a.tar", "gz"))
        #expect(OrbLabel.split("dot.") == ("dot.", ""))
    }
}
