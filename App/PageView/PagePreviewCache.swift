import UIKit

/// In-memory LRU of rendered page previews, keyed by page id. Previews are a
/// regenerable cache (spec §10) — never written into the package. Bounded so a
/// 200-page notebook never pins hundreds of bitmaps in memory.
@MainActor
final class PagePreviewCache {
    private let capacity: Int
    private var images: [UUID: UIImage] = [:]
    /// Most-recently-used last.
    private var order: [UUID] = []

    init(capacity: Int = 24) {
        self.capacity = max(1, capacity)
    }

    func preview(for pageID: UUID) -> UIImage? {
        guard let image = images[pageID] else { return nil }
        touch(pageID)
        return image
    }

    func setPreview(_ image: UIImage, for pageID: UUID) {
        images[pageID] = image
        touch(pageID)
        evictIfNeeded()
    }

    func invalidate(_ pageID: UUID) {
        images[pageID] = nil
        order.removeAll { $0 == pageID }
    }

    func removeAll() {
        images.removeAll()
        order.removeAll()
    }

    private func touch(_ pageID: UUID) {
        order.removeAll { $0 == pageID }
        order.append(pageID)
    }

    private func evictIfNeeded() {
        while order.count > capacity {
            let victim = order.removeFirst()
            images[victim] = nil
        }
    }
}
