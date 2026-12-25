// Asks macOS for one plain folder icon and draws it. On some virtual Macs this never comes back.
import AppKit
import UniformTypeIdentifiers

let icon = NSWorkspace.shared.icon(for: .folder)
guard let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 48, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
icon.draw(in: NSRect(x: 0, y: 0, width: 48, height: 48))
print("the icon service answers")
