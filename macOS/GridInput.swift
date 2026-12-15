import SwiftUI
import AppKit

struct TileBounds: PreferenceKey {
    static let defaultValue: [URL: CGRect] = [:]

    static func reduce(value: inout [URL: CGRect], nextValue: () -> [URL: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

enum GridSelection {
    static func rectangle(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    static func enclosed(in selection: CGRect, viewport: CGRect, tiles: [URL: CGRect]) -> Set<URL> {
        let area = selection.intersection(viewport)
        return Set(tiles.compactMap { url, bounds in
            let overlap = area.intersection(bounds)
            return overlap.width > 0 && overlap.height > 0 ? url : nil
        })
    }

    static func range(in ordered: [URL], from anchor: URL?, to end: URL) -> Set<URL> {
        guard let anchor, let first = ordered.firstIndex(of: anchor),
              let last = ordered.firstIndex(of: end) else { return [end] }
        return Set(ordered[min(first, last)...max(first, last)])
    }
}

struct GridInput: NSViewRepresentable {
    var didClick: () -> Void
    var shiftClick: (CGPoint) -> Void
    var boxChanged: (CGRect) -> Void
    var boxEnded: () -> Void
    var shortcut: (String) -> Bool

    func makeNSView(context: Context) -> InputView { InputView() }

    func updateNSView(_ view: InputView, context: Context) {
        view.actions = self
    }

    final class InputView: NSView {
        var actions: GridInput?
        private var monitor: Any?
        private var start: CGPoint?
        private var dragged = false
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            start = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]
            ) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, window.attachedSheet == nil,
                  let actions else { return event }
            let point = convert(event.locationInWindow, from: nil)
            switch event.type {
            case .leftMouseDown:
                guard bounds.contains(point) else { return event }
                if window.firstResponder is NSTextView { window.makeFirstResponder(nil) }
                actions.didClick()
                guard event.modifierFlags.contains(.shift) else { return event }
                start = point
                dragged = false
                return nil
            case .leftMouseDragged:
                guard let start else { return event }
                if dragged || hypot(point.x - start.x, point.y - start.y) >= 4 {
                    dragged = true
                    let clipped = CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX),
                                          y: min(max(point.y, bounds.minY), bounds.maxY))
                    actions.boxChanged(GridSelection.rectangle(from: start, to: clipped))
                }
                return nil
            case .leftMouseUp:
                guard start != nil else { return event }
                start = nil
                if dragged { actions.boxEnded() } else { actions.shiftClick(point) }
                return nil
            case .keyDown:
                guard !(window.firstResponder is NSTextView),
                      event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                      let key = event.charactersIgnoringModifiers?.lowercased(),
                      actions.shortcut(key) else { return event }
                return nil
            default:
                return event
            }
        }
    }
}
