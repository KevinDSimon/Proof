import UIKit

/// On iPhone, only the editor turns to landscape, where it shows the photo alone (#321); every
/// other screen stays in portrait. The Info.plist lists the landscape orientations so the editor
/// can allow them, and this delegate narrows them to portrait everywhere else. iPad turns
/// everywhere.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Whether the iPhone may turn to landscape now.
    private static var allowsLandscape = false

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Self.useMonospacedSystemText()
        return true
    }

    /// SF Mono in the text UIKit draws itself, which SwiftUI's `fontDesign` doesn't reach: bar
    /// titles and segmented controls (decision 0080). Each is sized for its text style at the text
    /// size Proof opened with.
    private static func useMonospacedSystemText() {
        func mono(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
            // The style's default size, scaled to the person's text size.
            let size = UIFont.preferredFont(forTextStyle: style,
                                            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
            let font = UIFont.monospacedSystemFont(ofSize: size, weight: weight)
            return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
        }
        let bar = UINavigationBar.appearance()
        bar.titleTextAttributes = [.font: mono(.headline, weight: .semibold)]
        bar.largeTitleTextAttributes = [.font: mono(.largeTitle, weight: .bold)]
        let segments = UISegmentedControl.appearance()
        segments.setTitleTextAttributes([.font: mono(.subheadline, weight: .regular)], for: .normal)
        segments.setTitleTextAttributes([.font: mono(.subheadline, weight: .semibold)], for: .selected)
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return .all }
        return Self.allowsLandscape ? .allButUpsideDown : .portrait
    }

    /// Allows or stops landscape on iPhone. Stopping it turns a phone held in landscape back to
    /// portrait.
    static func allowLandscape(_ allows: Bool) {
        guard UIDevice.current.userInterfaceIdiom == .phone, allows != allowsLandscape else { return }
        allowsLandscape = allows
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            if !allows {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
    }

    /// Turns the editor to the landscape orientation the phone is held in. The device's left is
    /// the interface's right.
    static func turnToLandscape(_ device: UIDeviceOrientation) {
        guard allowsLandscape, device.isLandscape else { return }
        let orientation: UIInterfaceOrientationMask = device == .landscapeLeft ? .landscapeRight : .landscapeLeft
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation))
        }
    }
}
