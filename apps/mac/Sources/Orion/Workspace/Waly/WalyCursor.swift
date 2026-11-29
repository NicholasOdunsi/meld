import AppKit

/// While Waly listens, your arrow becomes the wand: the art mirrored so the star
/// sits top-left like an arrow tip, with the hot spot on the star.
enum WalyCursor {
    @MainActor private static var pushed = false
    @MainActor private static var cursor: NSCursor?

    @MainActor static func push() {
        guard !pushed, let cursor = make() else { return }
        cursor.push()
        pushed = true
    }

    @MainActor static func pop() {
        guard pushed else { return }
        NSCursor.pop()
        pushed = false
    }

    /// Web views and text views reset the cursor from their cursor rects as the
    /// mouse moves. While the wand is pushed, set it again so it stays visible.
    /// Doesn't touch the cursor stack, so push/pop stay balanced.
    @MainActor static var isPushed: Bool { pushed }

    @MainActor static func reassert() {
        guard pushed else { return }
        cursor?.set()
    }

    /// 16×37 pt: half the 32×74 art, crisp on Retina.
    @MainActor private static func make() -> NSCursor? {
        if let cursor { return cursor }
        guard let wand = WorkspaceArt.image(.wand) else { return nil }
        let size = NSSize(width: 16, height: 37)
        // Drawn once into a 2× bitmap now, on the main thread. (A drawing-handler image
        // would be redrawn by AppKit later, possibly off the main thread.)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 74,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        bitmap.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .none
        let transform = NSAffineTransform()
        transform.translateX(by: size.width, yBy: 0)
        transform.scaleX(by: -1, yBy: 1)
        transform.concat()
        wand.draw(in: NSRect(origin: .zero, size: size))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let mirrored = NSImage(size: size)
        mirrored.addRepresentation(bitmap)
        // The star's centre in the mirrored art, measured from the top-left.
        let made = NSCursor(image: mirrored, hotSpot: NSPoint(x: 4, y: 6))
        cursor = made
        return made
    }
}
