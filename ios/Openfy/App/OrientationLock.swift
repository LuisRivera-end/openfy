import SwiftUI
import UIKit

@MainActor
final class OrientationLock: NSObject, UIApplicationDelegate {
    // Openfy supports a single window scene.
    private static var mask: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.mask
    }

    static func setVideoFullscreen(_ enabled: Bool) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.session.role == .windowApplication && $0.activationState == .foregroundActive })
        else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: enabled ? .landscape : .portrait))
    }

    fileprivate static func allowLandscape(_ allowed: Bool) {
        mask = allowed ? .allButUpsideDown : .portrait
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.session.role == .windowApplication }) else { return }

        var controller = scene.keyWindow?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        if !allowed {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        }
    }
}

extension View {
    /// Apply to the visible player or music video content inside its navigation stack.
    /// Disable while presenting a portrait-only sheet.
    @MainActor
    func allowsMediaRotation(_ enabled: Bool = true) -> some View {
        onAppear { OrientationLock.allowLandscape(enabled) }
            .onChange(of: enabled) { _, allowed in OrientationLock.allowLandscape(allowed) }
            .onDisappear { OrientationLock.allowLandscape(false) }
    }
}
