import SwiftUI

/// Tells what is in front of the screen it is the background of. It asks UIKit, so a sheet, an alert, a menu or a pushed screen is
/// noticed without saying anything itself. Not noticed: a view that is drawn on top within the same screen.
struct CoverWatcher: UIViewRepresentable {
    let changed: (ScannerUse.Cover) -> Void

    func makeUIView(context: Context) -> Watcher { Watcher(changed) }
    func updateUIView(_ view: Watcher, context: Context) {}
    static func dismantleUIView(_ view: Watcher, coordinator: ()) { view.stop() }

    final class Watcher: UIView {
        private let changed: (ScannerUse.Cover) -> Void
        private var cover: ScannerUse.Cover?
        private var observer: CFRunLoopObserver?

        init(_ changed: @escaping (ScannerUse.Cover) -> Void) {
            self.changed = changed
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            // UIKit doesn't announce what it presents. It does so on the main thread, so looking each time that has finished
            // something misses nothing. It takes about a microsecond.
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.look() }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func stop() {
            if let observer { CFRunLoopObserverInvalidate(observer) }
            observer = nil
        }

        private func look() {
            let now = current
            guard now != cover else { return }
            cover = now
            changed(now)
        }

        private var current: ScannerUse.Cover {
            // Another screen has taken its place.
            guard window != nil else { return .covered }
            var responder: UIResponder? = next
            while let it = responder, !(it is UIViewController) { responder = it.next }
            // Also what a screen around this one presents, such as the tabs.
            guard let front = (responder as? UIViewController)?.presentedViewController else { return .none }
            return front.isBeingDismissed ? .leaving : .covered
        }
    }
}
