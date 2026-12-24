import UIKit

@main
final class TunaApp: UIResponder, UIApplicationDelegate {
    let tuna = CarriedTuna()
    private(set) var problem: Error?

    func application(_ app: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        do { try tuna.start() } catch { problem = error }
        return true
    }

    func application(_ app: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = TunaScene.self
        return configuration
    }
}

final class TunaScene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var background = UIBackgroundTaskIdentifier.invalid

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene, let app = UIApplication.shared.delegate as? TunaApp else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = TunaViewController(tuna: app.tuna, problem: app.problem)
        window.makeKeyAndVisible()
        self.window = window
    }

    // iOS stops the app soon after it leaves the screen. Tuna writes what was typed as it is typed, and where the cursor is
    // once it has been idle for a second, so it is given two.
    func sceneWillResignActive(_ scene: UIScene) {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "Tuna writes its files") { [weak self] in self?.endBackground() }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        let task = background
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.background == task { self?.endBackground() }
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) { endBackground() }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }
}
