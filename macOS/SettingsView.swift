import SwiftUI

struct SettingsView: View {
    @Bindable var settings: Settings

    var body: some View {
        Form {
            Picker("When quitting:", selection: $settings.whenQuitting) {
                ForEach(QuitChoice.allCases, id: \.self) { Text($0.title) }
            }
            Toggle("Start Tuna at login", isOn: Binding(get: { settings.startsAtLogin }, set: settings.setStartsAtLogin))
            if let problem = settings.loginProblem {
                Text(problem).font(.callout).foregroundStyle(.secondary)
            }
            Picker("Title bar:", selection: $settings.titleBar) {
                ForEach(TitleBar.allCases, id: \.self) { Text($0.title) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
