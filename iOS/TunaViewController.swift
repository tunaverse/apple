import GameController
import SwiftUI
import UIKit
import WebKit

/// Tuna's page over the whole screen, or what went wrong in its place.
final class TunaViewController: UIViewController {
    let page: InstancePage
    private let tuna: CarriedTuna
    private let scheme = TunaScheme(socketFile: CarriedTuna.socketFile)
    private var problem: Error?
    private var trouble: UIViewController?
    private var isLoaded = false
    private var observers: [NSKeyValueObservation] = []
    private lazy var keys = KeyRow(menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] in $0(self.map { [$0.keepKeysAction] } ?? []) }]))
    private lazy var pageOverKeys = page.view.bottomAnchor.constraint(equalTo: keys.topAnchor)
    private lazy var pageToBottom = page.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
    private var isKeyboardOpen = false
    /// Known only once the page is drawn, some time after it has loaded.
    private var pageColor: UIColor?
    /// Lies over the web view till then, which is white even in the dark. Were the web view transparent instead, it would
    /// never tell the page's colour.
    private let cover = UIView()

    init(tuna: CarriedTuna, problem: Error?) {
        self.tuna = tuna
        self.problem = problem
        page = InstancePage(view: PageView(frame: .zero, configuration: InstancePage.configuration(scheme, for: TunaScheme.name)))
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not made from a storyboard") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(resource: .page)
        let web = page.view
        web.translatesAutoresizingMaskIntoConstraints = false
        web.scrollView.bounces = false
        view.addSubview(web)
        cover.backgroundColor = view.backgroundColor
        for part in [cover, keys] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        // The page is laid out in what the keyboard and the keys over it leave, so the line being typed is never under them.
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.topAnchor), web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keys.leadingAnchor.constraint(equalTo: view.leadingAnchor), keys.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keys.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            cover.topAnchor.constraint(equalTo: web.topAnchor), cover.leadingAnchor.constraint(equalTo: web.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: web.trailingAnchor), cover.bottomAnchor.constraint(equalTo: web.bottomAnchor),
        ])
        placeKeys()
        keys.send = { [page] in page.send($0) }
        keys.onKeyboardKey = { [weak self] in self?.toggleKeyboard() }
        page.onModifiersUsed = { [keys] in keys.used($0) }
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanges), name: name, object: nil)
        }
        page.keepsToInstance = true
        page.onOpenOutside = { UIApplication.shared.open($0) }
        page.download = { [scheme] url, name in try await scheme.download(url, suggestedName: name) }
        page.onDownloaded = { [weak self] in self?.downloaded($0) }
        page.onNewDocument = { [scheme] in scheme.sayGoodbye() }
        page.onLoad = { [weak self] in self?.pageIsLoaded() }
        page.onHello = { [weak self] in self?.keys.tellHeld() }
        page.onFailure = { [weak self] _, reason in self?.showTrouble(reason) }
        observers = [web.observe(\.underPageBackgroundColor) { [weak self] web, _ in
            MainActor.assumeIsolated { self?.pageColorChanged(web.underPageBackgroundColor) }
        }]
        NotificationCenter.default.addObserver(self, selector: #selector(takeKeys), name: .GCKeyboardDidConnect, object: nil)
        if let problem { return showTrouble("Tuna's folders cannot be made: \(problem.localizedDescription)") }
        page.load(TunaScheme.address)
        watchStart()
    }

    // MARK: Starting

    /// Tuna's page may never come, as when init.ss has an error before the line that loads web.
    private func watchStart() {
        withObservationTracking { _ = tuna.ended } onChange: { [weak self] in
            Task { @MainActor in self?.showTrouble("Tuna has ended.") }
        }
        Task { [weak self] in
            for second in 1... {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !isLoaded else { return }
                if tuna.reports != nil && tuna.quietTime > 6 || second >= 30 { return showTrouble("Tuna has started without its page.") }
            }
        }
    }

    private func pageIsLoaded() {
        isLoaded = true
        hideTrouble()
        takeKeys()
        // Of a white page there is no change of colour to hear of.
        Task { [cover] in
            try? await Task.sleep(for: .seconds(1))
            cover.isHidden = true
        }
    }

    private func showTrouble(_ reason: String) {
        hideTrouble()
        view.endEditing(true)
        let view = TroubleView(reason: reason, reports: tuna.reports, initFile: tuna.folders.initFile, reload: tuna.ended ? nil : { [weak self] in
            self?.hideTrouble()
            self?.page.load(TunaScheme.address)
        })
        let trouble = UIHostingController(rootView: view)
        addChild(trouble)
        trouble.view.frame = self.view.bounds
        trouble.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.view.addSubview(trouble.view)
        trouble.didMove(toParent: self)
        self.trouble = trouble
        page.view.isHidden = true
        setNeedsStatusBarAppearanceUpdate()
    }

    private func hideTrouble() {
        guard let trouble else { return }
        trouble.willMove(toParent: nil)
        trouble.view.removeFromSuperview()
        trouble.removeFromParent()
        self.trouble = nil
        page.view.isHidden = false
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: Keys

    private var keepsKeys: Bool {
        get { UserDefaults.standard.object(forKey: "keysWithoutKeyboard") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keysWithoutKeyboard") }
    }

    private var keepKeysAction: UIAction {
        UIAction(title: "Show Keys Without Keyboard", state: keepsKeys ? .on : .off) { [weak self] _ in
            self?.keepsKeys.toggle()
            self?.placeKeys()
        }
    }

    private func placeKeys() {
        let isShown = isKeyboardOpen || keepsKeys
        keys.isHidden = !isShown
        (pageToBottom.isActive, pageOverKeys.isActive) = (false, false)
        (isShown ? pageOverKeys : pageToBottom).isActive = true
    }

    @objc private func keyboardChanges(_ note: Notification) {
        isKeyboardOpen = note.name == UIResponder.keyboardWillShowNotification
        placeKeys()
    }

    private func toggleKeyboard() {
        if isKeyboardOpen { return _ = page.view.endEditing(true) }
        page.view.becomeFirstResponder()
        page.send(["type": "open-keyboard"])
    }

    /// Gives the page the keys of a hardware keyboard before anything is touched. Without one it stays as it is, since
    /// that would bring up the keyboard on the screen.
    @objc private func takeKeys() {
        if isLoaded, trouble == nil, GCKeyboard.coalesced != nil { page.view.becomeFirstResponder() }
    }

    // MARK: Files

    private func downloaded(_ result: Result<URL, Error>) {
        switch result {
        case .success(let file):
            let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = view
            present(sheet, animated: true)
        case .failure(let error):
            let alert = UIAlertController(title: "The download failed", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
        }
    }

    // MARK: Colours

    // The status bar lies over the page's own background, whose theme need not be the phone's.
    private func pageColorChanged(_ color: UIColor?) {
        guard let color else { return }
        pageColor = color
        cover.isHidden = true
        view.backgroundColor = color
        keys.setColor(color, isDark: preferredStatusBarStyle == .lightContent)
        setNeedsStatusBarAppearanceUpdate()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        var white: CGFloat = 0
        guard trouble == nil, pageColor?.resolvedColor(with: traitCollection).getWhite(&white, alpha: nil) == true else { return .default }
        return white < 0.5 ? .lightContent : .darkContent
    }
}

/// Tuna's page, without the bar that iOS puts over the keyboard for going between the fields of a form.
private final class PageView: WKWebView {
    override var inputAccessoryView: UIView? { nil }
}
