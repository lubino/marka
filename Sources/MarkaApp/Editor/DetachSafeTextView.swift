import AppKit

/// A text view that outlives the work AppKit queues when it leaves its window.
///
/// Leaving a window makes NSTextView queue `updateDragTypeRegistration` on the main run loop. On
/// macOS 26 that block does not keep the view alive, so a view freed right after its window closed
/// (the untouched "Untitled" that gives way to an opened file) crashed Marka in `objc_msgSend`.
/// Every text view in Marka is one of these.
class DetachSafeTextView: NSTextView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        // Run loop blocks run in order, so this one comes after AppKit's; the extra main queue turn
        // covers a block AppKit adds for another mode.
        RunLoop.main.perform(inModes: [.default]) {
            DispatchQueue.main.async { withExtendedLifetime(self) {} }
        }
    }
}
