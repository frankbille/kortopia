import SwiftUI

/// Tells what is in front of the screen it is the background of. It asks UIKit, so a sheet, an alert, a menu or a pushed screen is
/// noticed without saying anything itself. Not noticed: a view that is drawn on top within the same screen.
struct CoverWatcher: UIViewRepresentable {
    /// Called over and over, also when nothing changed.
    let found: (ScannerUse.Cover) -> Void

    func makeUIView(context: Context) -> Watcher { Watcher(found) }
    func updateUIView(_ view: Watcher, context: Context) {}
    static func dismantleUIView(_ view: Watcher, coordinator: ()) { view.stop() }

    final class Watcher: UIView {
        private let found: (ScannerUse.Cover) -> Void
        private var observer: CFRunLoopObserver?

        init(_ found: @escaping (ScannerUse.Cover) -> Void) {
            self.found = found
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            // UIKit doesn't announce what it presents. It does so on the main thread, so looking each time that has finished
            // something misses nothing. It takes a few microseconds.
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [weak self] _, _ in
                MainActor.assumeIsolated { self.map { $0.found($0.cover) } }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func stop() {
            if let observer { CFRunLoopObserverInvalidate(observer) }
            observer = nil
        }

        private var cover: ScannerUse.Cover {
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
