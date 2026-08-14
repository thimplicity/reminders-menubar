import AppKit
import Combine

@MainActor
final class DetachedWindowController: NSObject, ObservableObject {
    static let shared = DetachedWindowController()

    @Published private(set) var isDetached = false
    private(set) var window: NSWindow?

    private var alwaysOnTopCancellable: AnyCancellable?
    private var resizeObserver: NSObjectProtocol?

    private override init() {
        super.init()
    }

    // MARK: - Public actions

    func toggle() {
        if isDetached {
            reattach()
        } else {
            _ = detach(atScreenOrigin: nil)
        }
    }

    func bringToFront() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Moves the shared content view controller out of the popover and into a standalone window.
    /// Returns the window so callers (e.g. a drag gesture) can keep repositioning it live.
    @discardableResult
    func detach(atScreenOrigin origin: NSPoint?) -> NSWindow? {
        guard !isDetached else { return window }
        guard RemindersService.shared.isAuthorized else { return nil }

        let popover = AppDelegate.shared.popover
        // NOTE: Avoid tearing the view away from underneath an active sheet (e.g. the new/edit reminder sheet).
        if let sourceWindow = popover.contentViewController?.view.window, sourceWindow.attachedSheet != nil {
            return nil
        }

        let contentViewController = AppDelegate.shared.mainContentViewController
        let size = popover.contentSize

        let newWindow = Self.makeWindow(size: size)
        newWindow.delegate = self
        newWindow.contentViewController = contentViewController

        popover.performClose(nil)
        popover.contentViewController = nil

        newWindow.setFrameOrigin(origin ?? defaultOrigin(size: size))
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        window = newWindow
        isDetached = true

        observeAlwaysOnTopPreference()
        observeResize(of: newWindow)

        return newWindow
    }

    private func reattach() {
        guard isDetached, let window else { return }
        // NOTE: Mirrors the guard in detach(atScreenOrigin:) — don't reparent from underneath an active sheet.
        guard window.attachedSheet == nil else { return }

        alwaysOnTopCancellable = nil
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        resizeObserver = nil

        let contentViewController = window.contentViewController
        window.delegate = nil
        window.contentViewController = nil
        AppDelegate.shared.popover.contentViewController = contentViewController

        window.orderOut(nil)
        self.window = nil
        isDetached = false
    }

    // MARK: - Always-on-top preference

    private func observeAlwaysOnTopPreference() {
        applyWindowLevel()
        alwaysOnTopCancellable = UserPreferences.shared.$detachedWindowAlwaysOnTop
            .dropFirst()
            .sink { [weak self] _ in
                self?.applyWindowLevel()
            }
    }

    private func applyWindowLevel() {
        window?.level = UserPreferences.shared.detachedWindowAlwaysOnTop ? .floating : .normal
    }

    // MARK: - Size persistence

    private func observeResize(of window: NSWindow) {
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didEndLiveResizeNotification,
            object: window,
            queue: .main
        ) { [weak window] _ in
            MainActor.assumeIsolated {
                guard let window else { return }
                AppDelegate.shared.setMainPopoverSize(size: window.frame.size, persist: true)
            }
        }
    }

    // MARK: - Positioning

    private func defaultOrigin(size: NSSize) -> NSPoint {
        guard let button = AppDelegate.shared.statusBarItem.button,
              let buttonWindow = button.window else {
            let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1_440, height: 900)
            return NSPoint(x: screenFrame.midX - size.width / 2, y: screenFrame.midY - size.height / 2)
        }
        let buttonFrameInWindow = button.convert(button.bounds, to: nil)
        let buttonFrameOnScreen = buttonWindow.convertToScreen(buttonFrameInWindow)
        return NSPoint(
            x: buttonFrameOnScreen.midX - size.width / 2,
            y: buttonFrameOnScreen.minY - size.height - 4
        )
    }

    // MARK: - Window factory

    private static func makeWindow(size: NSSize) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppConstants.appName
        window.isReleasedWhenClosed = false
        window.minSize = MainPopoverSizing.minSize
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.tabbingMode = .disallowed
        return window
    }
}

// MARK: - NSWindowDelegate

extension DetachedWindowController: NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.attachedSheet == nil
    }

    func windowWillClose(_ notification: Notification) {
        reattach()
    }
}
