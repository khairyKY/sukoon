import SwiftUI

/// The way into the test section from the Sukoon app: hold the app's icon, then "For testing".
/// Out of the way of everyday use, and nothing on the page itself changes.
@MainActor
enum LabDoor {
    static let shortcut = "com.sukoon.app.testing"

    /// At launch, also in the background: this is what hands a kept Bluetooth connection back to the alarm test.
    static func wake() { _ = Lab.shared; _ = OwnSensor.shared }

    static func open(_ item: UIApplicationShortcutItem?, over window: UIWindow?) {
        guard item?.type == shortcut || UserDefaults.standard.bool(forKey: "openLab") else { return } // -openLab YES: the GitHub picture
        // Once the page is on screen; presenting during launch does nothing.
        DispatchQueue.main.async {
            guard let root = window?.rootViewController, root.presentedViewController == nil else { return }
            let lab = UIHostingController(rootView: LabView { [weak root] in root?.dismiss(animated: true) })
            lab.modalPresentationStyle = .fullScreen
            root.present(lab, animated: true)
        }
    }
}
