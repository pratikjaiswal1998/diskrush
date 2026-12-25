// Waits until the app with this name shows a window of its own. Usage: swift window-check.swift NAME
import CoreGraphics
import Foundation

let name = CommandLine.arguments[1]
for _ in 0..<60 {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in windows where window[kCGWindowOwnerName as String] as? String == name && window[kCGWindowLayer as String] as? Int == 0 {
        print("window: \(window[kCGWindowBounds as String] ?? "")")
        exit(0)
    }
    Thread.sleep(forTimeInterval: 0.5)
}
print("no window after 30 seconds")
exit(1)
