import CoreGraphics
import Foundation

/// Phone, tablet and desktop frames laid out beside a Star area.
public enum PreviewSizes {
    public static let widths: [(name: String, size: CGSize)] = [
        ("Phone", CGSize(width: 390, height: 844)),
        ("Tablet", CGSize(width: 834, height: 1112)),
        ("Desktop", CGSize(width: 1440, height: 900)),
    ]

    /// The task id is the suffix of `star-section-<taskId>`. The prefix match ignores case.
    public static func taskID(of elementID: String) -> String? {
        let prefix = "star-section-"
        guard elementID.lowercased().hasPrefix(prefix) else { return nil }
        let suffix = String(elementID.dropFirst(prefix.count))
        return suffix.isEmpty ? nil : suffix
    }

    /// Three frames in a row, 80 pt to the right of the Star and 80 pt apart, tops aligned with the Star.
    public static func frames(for star: BoardElement, ids: BoardIDs) -> [BoardElement] {
        guard let taskID = taskID(of: star.id) else { return [] }
        let area = BoardGeometry.box(of: star)
        let gap: CGFloat = 80
        var x = area.maxX + gap
        var frames: [BoardElement] = []
        frames.reserveCapacity(widths.count)
        for (name, size) in widths {
            let rect = CGRect(x: x, y: area.minY, width: size.width, height: size.height)
            var frame = BoardFactory.frame(rect: rect, name: name, ids: ids)
            frame.customData = [
                "orionPreviewOf": .string(taskID),
                "orionPreviewWidth": .int(Int(size.width.rounded())),
            ]
            frames.append(frame)
            x += size.width + gap
        }
        return frames
    }

    /// The size frames for one task. Other tasks, deleted frames and ordinary shapes are left out.
    public static func existing(for taskID: String, in elements: [BoardElement]) -> [BoardElement] {
        elements.filter { element in
            guard element.kind == .frame, !element.isDeleted else { return false }
            guard element.customData?["orionPreviewOf"]?.stringValue == taskID else { return false }
            guard let width = element.customData?["orionPreviewWidth"]?.intValue else { return false }
            return widths.contains { Int($0.size.width.rounded()) == width }
        }
    }
}
