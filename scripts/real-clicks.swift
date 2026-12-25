// Temporary, for test machines only: clicks in the app's window with the system's mouse, and takes a picture after each click.
// Usage: swift real-clicks.swift NAME FOLDER
import AppKit

guard ProcessInfo.processInfo.environment["CI"] != nil else { print("only on a test machine"); exit(1) }
guard CGPreflightPostEventAccess() else { print("NOT ALLOWED: this machine doesn't let programs click"); exit(0) }
let name = CommandLine.arguments[1], folder = CommandLine.arguments[2]
func frame() -> CGRect? {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return all.first { $0[kCGWindowOwnerName as String] as? String == name && $0[kCGWindowLayer as String] as? Int == 0 }
        .flatMap { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary) }
}
func picture(_ file: String) {
    let task = Process(); task.executableURL = URL(filePath: "/usr/sbin/screencapture"); task.arguments = ["-x", "\(folder)/\(file).png"]
    try? task.run(); task.waitUntilExit()
}
func click(_ p: CGPoint) {
    for (type, wait) in [(CGEventType.mouseMoved, 0.2), (.leftMouseDown, 0.1), (.leftMouseUp, 0.1)] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: wait)
    }
}
guard let window = frame() else { print("no window"); exit(1) }
print("window \(window)")
picture("0-before")
// From the right edge, 32 points from the top.
for (file, x) in [("1-biggest-files", 77.0), ("2-folders", 164.0), ("3-biggest-files-again", 77.0), ("4-folders-again", 164.0)] {
    click(CGPoint(x: window.maxX - x, y: window.minY + 32)); Thread.sleep(forTimeInterval: 1.5)
    picture(file); print("\(file): window now \(frame().map(String.init(describing:)) ?? "gone")")
}
