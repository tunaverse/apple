import SwiftUI

/// Shown while Tuna's page has not come.
struct StartingView: View {
    let initFile: String
    /// How many files Tuna has compiled so far, and what it has reported.
    let progress: () async -> (compiled: Int, reports: String?)
    @State private var compiled = 0
    @State private var reports: String?
    @State private var isEditing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(compiled > 0 ? "Installing your plugins…" : "Starting Tuna…").font(.title2.bold())
                }
                Text("The first start downloads and compiles your plugins, which can take a few minutes. Keep Tuna open.")
                if compiled > 0 { Text("^[\(compiled) file](inflect: true) compiled").foregroundStyle(.secondary).monospacedDigit() }
                if let reports {
                    Text(reports).font(.footnote.monospaced()).textSelection(.enabled).accessibilityIdentifier("reports")
                    Button("Edit init.ss") { isEditing = true }
                    Text("A change to init.ss counts from the next start: close Tuna in the app switcher and open it again.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .background(Color(uiColor: .systemBackground))
        .sheet(isPresented: $isEditing) { InitFileEditor(file: initFile) }
        .task {
            while !Task.isCancelled {
                (compiled, reports) = await progress()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// Why Tuna's page is not there, and the means to mend it: init.ss is the one file that can stop it.
struct TroubleView: View {
    let reason: String
    let reports: String?
    let initFile: String
    /// Asks for the page again, where that can help.
    let reload: (() -> Void)?
    @State private var isEditing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(reason).font(.title2.bold())
                if let reports { Text(reports).font(.footnote.monospaced()).textSelection(.enabled).accessibilityIdentifier("reports") }
                Text("Mend init.ss here, or rename it in the Files app, in the folder Tuna › tuna: Tuna then writes a new one. Then close Tuna in the app switcher and open it again.")
                Button("Edit init.ss") { isEditing = true }.buttonStyle(.borderedProminent)
                if let reload { Button("Try Again", action: reload) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .background(Color(uiColor: .systemBackground))
        .sheet(isPresented: $isEditing) { InitFileEditor(file: initFile) }
    }
}

private struct InitFileEditor: View {
    let file: String
    @State private var text = ""
    @State private var problem: String?
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.footnote.monospaced())
                .focused($isFocused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable)
                .navigationTitle("init.ss")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
                }
        }
        .onAppear {
            attempt { text = try String(contentsOfFile: file, encoding: .utf8) }
            isFocused = true
        }
        .alert("init.ss", isPresented: .constant(problem != nil), actions: { Button("OK") { problem = nil } }, message: { Text(problem ?? "") })
    }

    private func save() {
        attempt {
            try text.write(toFile: file, atomically: true, encoding: .utf8)
            dismiss()
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }
}
