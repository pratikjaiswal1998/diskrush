// Waits until the app with this name shows a window of its own, fully inside a screen. Usage: swift window-check.swift NAME
import CoreGraphics
import Foundation

let name = CommandLine.arguments[1]
var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
CGGetActiveDisplayList(16, &ids, &count)
let screens = ids.prefix(Int(count)).map(CGDisplayBounds)
var seen = "no window"
for _ in 0..<60 {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in windows where window[kCGWindowOwnerName as String] as? String == name && window[kCGWindowLayer as String] as? Int == 0 {
        guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { continue }
        seen = "window: \(frame) on screens \(screens)"
        if screens.contains(where: { $0.contains(frame) }) { print(seen); exit(0) }
    }
    Thread.sleep(forTimeInterval: 0.5)
}
print("after 30 seconds: \(seen)")
exit(1)
