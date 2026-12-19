import AppKit
import OrionAppCore
import WebKit

extension WalyCapture {
    /// Keep the combined cost of five circles below the task's context budget.
    static func thumbnail(_ data: Data) -> String? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        for edge in [384, 256, 160] {
            let scale = min(1, CGFloat(edge) / max(image.size.width, image.size.height))
            let width = max(1, Int(image.size.width * scale))
            let height = max(1, Int(image.size.height * scale))
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
            NSGraphicsContext.restoreGraphicsState()
            if let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.7]),
               jpeg.count <= 15000 { return jpeg.base64EncodedString() }
        }
        return nil
    }

    /// Flow maps stretch a page picture into each node, including smaller side
    /// branches. Undo each axis independently after undoing the board zoom.
    static func pageRegion(_ scene: CGRect, in box: CGRect, viewport: CGSize) -> CGRect {
        let xScale = viewport.width / box.width
        let yScale = viewport.height / box.height
        return CGRect(x: (scene.minX - box.minX) * xScale, y: (scene.minY - box.minY) * yScale,
                      width: scene.width * xScale, height: scene.height * yScale)
    }

    @MainActor
    static func screenBox(id: String, store: BoardStore, stream: StreamSnapshot,
                          elementID: String? = nil, intersecting scene: CGRect? = nil)
        -> (elementID: String, box: CGRect, viewport: CGSize)? {
        let boardID = "ds-" + id.lowercased()
        let boxes = store.elements.reversed().lazy.compactMap { element -> (elementID: String, box: CGRect, viewport: CGSize)? in
            if let elementID, element.id != elementID { return nil }
            guard !element.isDeleted, element.kind == .embeddable else { return nil }
            let box = BoardGeometry.box(of: element)
            if let scene, !box.intersects(scene) { return nil }
            if BoardFactory.screenID(fromLink: element.link)?.lowercased() == boardID { return (element.id, box, box.size) }
            guard let screen = stream.screens.first(where: { $0.id.lowercased() == id.lowercased() }) else { return nil }
            guard let flow = FlowCards.flow(for: element, flows: stream.flows, screens: stream.screens) else { return nil }
            if FlowCards.shownBoardScreenID(of: element, flows: stream.flows, screens: stream.screens)?.lowercased() == boardID {
                return (element.id, box, screen.pixelSize)
            }
            guard let node = flow.nodes.first(where: { $0.screenID?.lowercased() == id.lowercased() }),
                  let layout = FlowCards.map(for: element, flow: flow),
                  let item = layout.nodes.first(where: { $0.key == node.key }) else { return nil }
            return (element.id, item.rect.offsetBy(dx: box.minX, dy: box.minY), screen.pixelSize)
        }
        return boxes.first { item in scene.map { item.box.intersects($0) } ?? true }
    }

    @MainActor
    static func designCircle(_ local: CGRect, id: String, frame: FrameModel, webView: WKWebView) async -> ScreenCircle? {
        guard let stream = frame.visibleStream else { return nil }
        let boardID = "ds-" + id.lowercased()
        let size: CGSize
        let region: CGRect
        if NativeCanvas.isOn {
            if let page = CanvasCirclePages.hit(at: CGPoint(x: local.midX, y: local.midY)),
               let live = LiveScreenRegistry.current, live.elementID == page.elementID,
               live.boardScreenID.lowercased() == boardID {
                let rect = scaled(local, from: page.frame, by: page.cssZoom)
                let hit = await resolve(page.webView, rect: rect, files: live.files)
                if !hit.elements.isEmpty { return hit }
            }
            guard let store = board(in: frame) else { return nil }
            let scene = sceneRect(local, camera: store.camera)
            guard let hit = screenBox(id: id, store: store, stream: stream, intersecting: scene) else { return nil }
            size = hit.viewport
            region = pageRegion(scene, in: hit.box, viewport: size)
        } else {
            guard let hit = try? await webView.callAsyncJavaScript(
                "return window.__orionBoard?.screenRegion?.(x, y, id) ?? null;",
                arguments: ["x": local.midX, "y": local.midY, "id": id], in: nil, contentWorld: .page
            ) as? [Double], hit.count == 5, hit[4] > 0 else { return nil }
            size = CGSize(width: hit[2], height: hit[3])
            let width = local.width / hit[4], height = local.height / hit[4]
            region = CGRect(x: hit[0] - width / 2, y: hit[1] - height / 2, width: width, height: height)
        }
        // Sleeping frames are bitmaps. Reopen the saved document at the same
        // CSS size with the existing isolated renderer; never write the session.
        guard size.width > 0, size.height > 0, size.width <= 8192, size.height <= 8192 else { return nil }
        let opened = await frame.liveOpen(roomID: stream.roomID, boardScreenID: boardID, boardHTML: nil)
        guard case .ok(let session, let document, _, let files, _, _, _, _) = opened else { return nil }
        var result: ScreenCircle?
        if let document {
            result = await ScreenSnapshotter.withLivePage(document: document, size: size) { view in
                await resolve(view, rect: region, files: files)
            }
        }
        _ = await frame.liveClose(session: session)
        return result
    }

    @MainActor
    static func resolve(_ view: WKWebView, rect: CGRect, files: [String: String]) async -> ScreenCircle {
        let raw = try? await view.callAsyncJavaScript(hitScript, arguments: [
            "x": rect.minX, "y": rect.minY, "w": rect.width, "h": rect.height,
        ], in: nil, contentWorld: .defaultClient) as? String
        var elements = raw.flatMap { try? JSONDecoder().decode([ScreenCircle.Element].self, from: Data($0.utf8)) } ?? []
        for i in elements.indices {
            // Compiler tags use JavaScript UTF-16 offsets, including for JSX.
            guard let parts = elements[i].src?.split(separator: ":"), parts.count == 3,
                  let text = files[String(parts[0])] as NSString?,
                  let start = Int(parts[1]), let end = Int(parts[2]),
                  start >= 0, start < end, end <= text.length else { continue }
            elements[i].snippet = text.substring(with: NSRange(location: start, length: min(768, end - start)))
        }
        let png = await snapshot(view, local: rect)
        return ScreenCircle(elements: elements, jpeg: png.flatMap(thumbnail))
    }

    /// Prefer complete controls over their icons. A small circle inside a
    /// larger element falls back to its centre. Paths start at document.body.
    static let hitScript = """
    const root = document.body;
    const control = 'button,a,input,textarea,select,[role="button"],[data-meld-action]';
    const hits = new Set();
    for (const el of root.querySelectorAll('*')) {
      const r = el.getBoundingClientRect();
      if (!r.width || !r.height || r.left < x || r.top < y || r.right > x+w || r.bottom > y+h) continue;
      const top = document.elementFromPoint(r.x+r.width/2, r.y+r.height/2);
      if (top && el.contains(top)) hits.add(el.closest(control) || el);
    }
    const outer = [...hits].filter(el => {
      for (let p=el.parentElement; p; p=p.parentElement) if (hits.has(p)) return false;
      return true;
    });
    const center = document.elementFromPoint(x+w/2, y+h/2);
    if (!outer.length && center && center !== root && root.contains(center))
      outer.push(center.closest(control) || center);
    return JSON.stringify(outer.slice(0,5).map(el => {
      const path = [];
      for (let p=el; p && p!==root; p=p.parentElement)
        path.unshift(Array.prototype.indexOf.call(p.parentElement.children,p));
      const {x,y,width,height} = el.getBoundingClientRect();
      return {path, bounds:{x,y,width,height}, snippet:el.outerHTML.slice(0,768),
              src:el.getAttribute('data-orion-src') || undefined};
    }));
    """
}
