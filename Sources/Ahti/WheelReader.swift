import AhtiCore
import AppKit
import SwiftUI

/// SwiftUI has no wheel. The view lies under the map, takes no clicks and listens to the wheel and
/// the pinch only while the pointer is over it.
struct WheelReader: NSViewRepresentable {
    let act: (Wheel, CGPoint) -> Void

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) { view.act = act }
    static func dismantleNSView(_ view: Reader, coordinator: ()) { view.listen(false) }

    final class Reader: NSView {
        var act: (Wheel, CGPoint) -> Void = { _, _ in }
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); listen(window != nil) }

        func listen(_ on: Bool) {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = !on ? nil : NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                nonisolated(unsafe) let event = event
                return MainActor.assumeIsolated { self?.took(event) == true } ? nil : event
            }
        }

        func took(_ e: NSEvent) -> Bool {
            guard let window, e.window === window, window.attachedSheet == nil else { return false }
            let p = convert(e.locationInWindow, from: nil)
            guard bounds.contains(p) else { return false }
            if e.type == .magnify { act(.zoom(1 + e.magnification), p); return true }
            // After the fingers have left, the map stands still.
            guard e.momentumPhase.isEmpty else { return true }
            if let w = Wheel.turn(dx: e.scrollingDeltaX, dy: e.scrollingDeltaY, precise: e.hasPreciseScrollingDeltas, touch: !e.phase.isEmpty,
                                  inverted: e.isDirectionInvertedFromDevice, option: e.modifierFlags.contains(.option)) { act(w, p) }
            return true
        }
    }
}
