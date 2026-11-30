import AppKit

/// The editor's text container. Page breaks are full-width exclusion holes; a line fragment that
/// meets a hole is moved below it. Collapsed tables (and image lines) reserve their overlay's height
/// as `paragraphSpacing`, which is part of the fragment - and a table longer than a page has a
/// fragment taller than any page's text area. AppKit then finds no gap that fits it and drops it
/// below the *last* hole, so every relayout pass added pages behind it again (a 520 KB document
/// grew by 129 pages per pass to 1500+ pages, taking 17 s and hundreds of MB).
///
/// Such a fragment only needs its top - the collapsed source line - on a page: the reserved height
/// already includes the page gaps it crosses (`PageLayout.flowTableRows`), so it may span holes.
final class PagedTextContainer: NSTextContainer {
    /// Height of one page's text area. Fragments taller than this cannot fit between two holes.
    var pageContentHeight: CGFloat = .greatestFiniteMagnitude

    override func lineFragmentRect(
        forProposedRect proposedRect: NSRect,
        at characterIndex: Int,
        writingDirection baseWritingDirection: NSWritingDirection,
        remaining remainingRect: UnsafeMutablePointer<NSRect>?
    ) -> NSRect {
        guard proposedRect.height > pageContentHeight else {
            return super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex,
                                          writingDirection: baseWritingDirection, remaining: remainingRect)
        }
        var probe = proposedRect
        probe.size.height = 1
        let placed = super.lineFragmentRect(forProposedRect: probe, at: characterIndex,
                                            writingDirection: baseWritingDirection, remaining: remainingRect)
        guard !placed.isEmpty else { return placed }
        remainingRect?.pointee = .zero
        return NSRect(x: placed.minX, y: placed.minY, width: placed.width, height: proposedRect.height)
    }
}
