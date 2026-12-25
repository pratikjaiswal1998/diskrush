import AppKit

enum WindowSize {
    static let usual = CGSize(width: 1360, height: 860)
    /// Fits a MacBook with Larger Text, 1024 by 640 points, between the menu bar and the Dock.
    static let smallest = CGSize(width: 860, height: 520)

    /// The nearest place, and the nearest size, at which a window is fully inside the free part of the screen.
    static func fitted(_ window: CGRect, in free: CGRect) -> CGRect {
        let size = CGSize(width: min(window.width, max(free.width, smallest.width)), height: min(window.height, max(free.height, smallest.height)))
        // The top edge matters most: the window's buttons are there.
        let x = max(free.minX, min(window.minX, free.maxX - size.width))
        let top = min(free.maxY, max(window.maxY, free.minY + size.height))
        return CGRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }
    @MainActor static func fit(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen), let free = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let frame = fitted(window.frame, in: free)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }
}
