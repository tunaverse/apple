import SwiftUI

/// Shown in place of a page: while Tuna starts, when an instance cannot be reached, and to choose one.
struct StartView: View {
    struct Unreachable {
        let choice: Instances.Choice
        let url: URL
        let reason: String
    }

    let instances: Instances
    let tuna: LocalTuna
    let settings: Settings
    var problem: Unreachable?
    let choose: (Instances.Choice) -> Void
    @State private var address = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Tuna").font(.largeTitle.bold())
            if let problem {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Could not reach \(problem.url.absoluteString)").bold()
                    Text(problem.reason).foregroundStyle(.secondary)
                    Button("Retry") { choose(problem.choice) }.keyboardShortcut(.defaultAction)
                }
            }
            local
            if !instances.saved.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Instances").font(.headline)
                    ForEach(instances.saved, id: \.self) { url in
                        Button(url.absoluteString) { choose(.remote(url)) }.buttonStyle(.link)
                    }
                }
            }
            HStack {
                TextField("Address of a Tuna", text: $address, prompt: Text("https://tuna.example.org")).onSubmit(open)
                Button("Open", action: open).disabled(Instances.url(typed: address) == nil)
            }
        }
        .textFieldStyle(.roundedBorder)
        .frame(maxWidth: 480)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if settings.titleBar == .integrated { WindowDragArea().ignoresSafeArea() } }
    }

    @ViewBuilder private var local: some View {
        switch tuna.state {
        case .unknown, .running:
            Button("Open Tuna on This Mac") { choose(.local) }
        case .stopped:
            Button("Start Tuna on This Mac") { choose(.local) }
        case .missing:
            Text("Tuna is not installed on this Mac.").foregroundStyle(.secondary)
        case .starting(let line):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Starting Tuna…")
                }
                Text(line).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
        case .failed(let output):
            VStack(alignment: .leading, spacing: 8) {
                Text("Tuna did not start").bold()
                ScrollView {
                    Text(output).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 200)
                HStack {
                    Button("Try Again") { choose(.local) }
                    Button("Show Log") { NSWorkspace.shared.activateFileViewerSelecting([LocalTuna.log]) }
                }
            }
        }
    }

    private func open() {
        if let url = Instances.url(typed: address) { choose(.remote(url)) }
    }
}

/// Moves the window when pressed, where the content lies under a title bar that takes no clicks.
private struct WindowDragArea: NSViewRepresentable {
    final class Area: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ area: Area, context: Context) {}
}
