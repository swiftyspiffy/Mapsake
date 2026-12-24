import SwiftUI
import UIKit

/// Native sidebar selection uses tint as its fill; the floating tab strip uses it
/// as text. Read actual visibility so user toggles, window resizing and rotation
/// all choose the right contrast, without changing UIKit's delegates or materials.
struct TabSidebarVisibilityReader: UIViewControllerRepresentable {
    @Binding var isVisible: Bool

    private func updateVisibility(_ visible: Bool) {
        guard isVisible != visible else { return }
        // This is a contrast correction, not a new navigation animation. In
        // particular, do not inherit the native sidebar's rotation transaction.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { isVisible = visible }
    }

    func makeUIViewController(context: Context) -> Observer {
        let controller = Observer()
        controller.changed = updateVisibility
        return controller
    }

    func updateUIViewController(_ controller: Observer, context: Context) {
        controller.changed = updateVisibility
        controller.refresh()
    }

    final class Observer: UIViewController {
        var changed: ((Bool) -> Void)?
        private var refreshScheduled = false
        private var waitingForTransition = false

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            refresh()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            refresh()
        }

        func refresh() {
            guard !refreshScheduled, !waitingForTransition else { return }
            refreshScheduled = true
            // Do not mutate SwiftUI state inside its layout/update transaction.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshScheduled = false
                guard self.viewIfLoaded?.window != nil,
                      let tabs = self.tabBarController else { return }
                // A layout callback can precede the native sidebar transition's
                // completion. Updating TabView's tint during it invalidates the
                // same chrome being animated. Read its settled visibility instead.
                if let transition = tabs.transitionCoordinator ?? self.transitionCoordinator,
                   transition.isAnimated {
                    self.waitingForTransition = true
                    if transition.animate(alongsideTransition: nil, completion: { [weak self] _ in
                        self?.waitingForTransition = false
                        // Do not register with the same, completed coordinator again.
                        DispatchQueue.main.async { [weak self] in self?.applyCurrentVisibility() }
                    }) { return }
                    self.waitingForTransition = false
                }
                self.applyCurrentVisibility()
            }
        }

        private func applyCurrentVisibility() {
            guard viewIfLoaded?.window != nil, let tabs = tabBarController else { return }
            // Hidden, cached tab pages must not overwrite the active page's state.
            var ancestor: UIViewController? = self
            while let current = ancestor, current !== tabs.selectedViewController {
                ancestor = current.parent
            }
            guard ancestor != nil else { return }
            changed?(!tabs.sidebar.isHidden)
        }
    }
}
