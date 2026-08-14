import SwiftUI
import AppKit

struct DetachWindowButton: View {
    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject private var detachController = DetachedWindowController.shared

    var body: some View {
        DetachDragHandleRepresentable(isDetached: detachController.isDetached, isEnabled: isEnabled)
            .frame(width: 28, height: 28)
            .opacity(isEnabled ? 1 : 0.4)
            .help(
                detachController.isDetached
                    ? rmbLocalized(.reattachWindowButtonHelp)
                    : rmbLocalized(.detachWindowButtonHelp)
            )
    }
}

private struct DetachDragHandleRepresentable: NSViewRepresentable {
    let isDetached: Bool
    let isEnabled: Bool

    func makeNSView(context: Context) -> DetachDragHandleView {
        DetachDragHandleView()
    }

    func updateNSView(_ nsView: DetachDragHandleView, context: Context) {
        nsView.isDetached = isDetached
        nsView.isEnabled = isEnabled
    }
}

/// A self-contained AppKit control that both toggles detach-on-click and supports
/// tearing the popover off into a floating window by clicking and dragging.
///
/// This is implemented with a local event monitor (rather than a SwiftUI `DragGesture`)
/// because the drag needs to survive the popover being closed and its content view
/// being reparented into a brand-new `NSWindow` mid-gesture — a live SwiftUI gesture
/// recognizer would be torn down by that reparenting.
private final class DetachDragHandleView: NSView {
    var isDetached: Bool = false {
        didSet {
            guard oldValue != isDetached else { return }
            updateImage()
        }
    }

    var isEnabled: Bool = true

    private let imageView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var isHovering = false {
        didSet { updateBackground() }
    }

    private var dragMonitor: Any?
    private var dragStartLocation = NSPoint.zero
    private var anchorOffset = NSPoint.zero
    private var didExceedDragThreshold = false
    private var draggingWindow: NSWindow?
    private let dragThreshold: CGFloat = 4

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentTintColor = .labelColor
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateImage()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let dragMonitor {
            NSEvent.removeMonitor(dragMonitor)
        }
    }

    private func updateImage() {
        let symbol: RmbSymbol = isDetached ? .pinSlash : .pin
        imageView.image = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)
    }

    private func updateBackground() {
        layer?.backgroundColor = isHovering ? RmbColor.buttonHover.nsColor.cgColor : NSColor.clear.cgColor
    }

    // MARK: - Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
    }

    // MARK: - Click + drag-to-detach

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }

        dragStartLocation = NSEvent.mouseLocation
        didExceedDragThreshold = false
        draggingWindow = nil

        let sourceOrigin = AppDelegate.shared.popover.contentViewController?.view.window?.frame.origin
            ?? DetachedWindowController.shared.window?.frame.origin
            ?? dragStartLocation
        anchorOffset = NSPoint(
            x: dragStartLocation.x - sourceOrigin.x,
            y: dragStartLocation.y - sourceOrigin.y
        )

        dragMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handle(event)
            }
            return event
        }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDragged:
            handleDrag()
        case .leftMouseUp:
            handleMouseUp()
        default:
            break
        }
    }

    private func handleDrag() {
        let current = NSEvent.mouseLocation

        if !didExceedDragThreshold {
            let dx = current.x - dragStartLocation.x
            let dy = current.y - dragStartLocation.y
            guard (dx * dx + dy * dy).squareRoot() > dragThreshold else { return }

            let desiredOrigin = NSPoint(x: current.x - anchorOffset.x, y: current.y - anchorOffset.y)
            // NOTE: detach(atScreenOrigin:) can refuse (e.g. a sheet is attached) — in that case
            // keep waiting rather than swallowing the eventual click as a failed drag.
            guard let window = DetachedWindowController.shared.detach(atScreenOrigin: desiredOrigin) else { return }
            didExceedDragThreshold = true
            draggingWindow = window
            return
        }

        draggingWindow?.setFrameOrigin(NSPoint(x: current.x - anchorOffset.x, y: current.y - anchorOffset.y))
    }

    private func handleMouseUp() {
        if let dragMonitor {
            NSEvent.removeMonitor(dragMonitor)
        }
        dragMonitor = nil

        if !didExceedDragThreshold {
            DetachedWindowController.shared.toggle()
        }

        didExceedDragThreshold = false
        draggingWindow = nil
    }
}

#Preview {
    DetachWindowButton()
}
