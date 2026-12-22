import Foundation
import Observation
import ServiceManagement

enum TitleBar: String, CaseIterable {
    case hidden, buttons, full

    var title: String {
        switch self {
        case .hidden: "Hidden"
        case .buttons: "Window Buttons Only"
        case .full: "Full"
        }
    }
}

enum QuitChoice: String, CaseIterable {
    case ask, keep, stop

    var title: String {
        switch self {
        case .ask: "Ask"
        case .keep: "Keep Tuna running"
        case .stop: "Stop Tuna"
        }
    }
}

@Observable
final class Settings {
    private let defaults: UserDefaults
    private let agent = SMAppService.agent(plistName: "org.tungo.tuna-app.tuna.plist")

    var titleBar: TitleBar { didSet { defaults.set(titleBar.rawValue, forKey: "titleBar") } }
    var whenQuitting: QuitChoice { didSet { defaults.set(whenQuitting.rawValue, forKey: "whenQuitting") } }
    var zoom: Double { didSet { defaults.set(zoom, forKey: "zoom") } }
    private(set) var startsAtLogin: Bool
    private(set) var loginProblem: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        titleBar = defaults.string(forKey: "titleBar").flatMap(TitleBar.init) ?? .hidden
        whenQuitting = defaults.string(forKey: "whenQuitting").flatMap(QuitChoice.init) ?? .ask
        zoom = defaults.object(forKey: "zoom") as? Double ?? 1
        startsAtLogin = agent.status == .enabled
    }

    func setStartsAtLogin(_ on: Bool) {
        loginProblem = nil
        do {
            if on { try agent.register() } else { try agent.unregister() }
        } catch {
            loginProblem = error.localizedDescription
        }
        refreshLogin()
    }

    // The user can also change it in System Settings.
    func refreshLogin() {
        startsAtLogin = agent.status == .enabled
        if agent.status == .requiresApproval { loginProblem = "Allow Tuna under Login Items in System Settings." }
    }
}
